import SwiftUI
import QuickLook
import WebKit
#if !targetEnvironment(macCatalyst)
import ARKit

struct ARPreviewButton: View {
    let url: URL
    @State private var isPresented = false

    static var supported: Bool {
        #if DEBUG && targetEnvironment(simulator)
        ProcessInfo.processInfo.arguments.contains("-testARPreview")
        #else
        ARWorldTrackingConfiguration.isSupported
        #endif
    }

    var body: some View {
        Button("View in AR", systemImage: "arkit") { isPresented = true }
            .buttonStyle(.borderedProminent)
            .sheet(isPresented: $isPresented) {
                VStack(spacing: 0) {
                    // Keep the exit outside Quick Look, even when its controls are hidden.
                    Button("Done") { isPresented = false }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("closeARPreview")
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.horizontal)
                        .padding(.vertical, 8)
                    USDPreview(url: url)
                }
                .presentationDragIndicator(.visible)
            }
    }
}

private struct USDPreview: UIViewControllerRepresentable {
    let url: URL
    func makeCoordinator() -> Document { Document(url: url) }
    func makeUIViewController(context: Context) -> QLPreviewController {
        let viewer = QLPreviewController()
        viewer.dataSource = context.coordinator
        return viewer
    }
    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}

    final class Document: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            ARQuickLookPreviewItem(fileAt: url)
        }
    }
}

#endif

/// Serve the same offline renderer on Apple platforms. Only selected files have numbered routes.
struct ExtendedViewer: UIViewRepresentable {
    let source: ModelSource
    @Environment(\.dismiss) private var dismiss
    // A model opened on launch can create the web view before the window adopts Orbit's theme.
    @AppStorage("darkTheme") private var darkTheme = true

    func makeCoordinator() -> LocalFiles { LocalFiles(source: source, dismiss: dismiss) }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        let handler = context.coordinator
        config.setURLSchemeHandler(handler, forURLScheme: "orbit-local")
        for name in ["snapshot", "closeViewer"] {
            config.userContentController.add(handler, name: name)
        }
        let entries = handler.urls.enumerated().map { ["name": $0.element.lastPathComponent, "path": "imports/\($0.offset)"] }
        let json = String(decoding: (try? JSONEncoder().encode(entries)) ?? Data(), as: UTF8.self)
        let script = "window.orbitFiles=\(json);window.orbitDark=\(darkTheme);"
        config.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let view = WKWebView(frame: .zero, configuration: config)
        view.scrollView.isScrollEnabled = false
        view.navigationDelegate = handler
        view.load(URLRequest(url: URL(string: "orbit-local://viewer/index.html")!))
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {}

    final class LocalFiles: NSObject, WKURLSchemeHandler, WKScriptMessageHandler, WKNavigationDelegate {
        let urls: [URL]
        let dismiss: DismissAction
        init(source: ModelSource, dismiss: DismissAction) {
            urls = [source.url] + source.companions.map { source.url.deletingLastPathComponent().appendingPathComponent($0) }
            self.dismiss = dismiss
        }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            decisionHandler(action.request.url?.absoluteString == "orbit-local://viewer/index.html" ? .allow : .cancel)
        }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame, message.frameInfo.request.url?.scheme == "orbit-local" else { return }
            if message.name == "closeViewer" { dismiss(); return }
            if let base64 = message.body as? String, base64.count < 32_000_000,
               let data = Data(base64Encoded: base64), let image = UIImage(data: data) { Share.present([image]) }
        }
        func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
            guard let url = task.request.url, url.host == "viewer" else { task.didFailWithError(URLError(.badURL)); return }
            let path = String(url.path.dropFirst())
            let file: URL?
            let mime: String
            if path.hasPrefix("imports/"), let i = Int(path.dropFirst(8)), urls.indices.contains(i) {
                file = urls[i]
                mime = "application/octet-stream"
            } else {
                let types = ["html":"text/html","css":"text/css","js":"text/javascript","wasm":"application/wasm",
                             "png":"image/png","svg":"image/svg+xml","woff2":"font/woff2"]
                guard let type = types[url.pathExtension], !path.contains("..") else { task.didFailWithError(URLError(.badURL)); return }
                file = Bundle.main.resourceURL?.appendingPathComponent("dist").appendingPathComponent(path)
                mime = type
            }
            guard let file, let data = try? Data(contentsOf: file, options: .mappedIfSafe),
                  let response = response(url, mime: mime, size: data.count) else { task.didFailWithError(URLError(.fileDoesNotExist)); return }
            task.didReceive(response)
            task.didReceive(data)
            task.didFinish()
        }
        private func response(_ url: URL, mime: String, size: Int) -> HTTPURLResponse? {
            var headers = ["Content-Type": mime, "Access-Control-Allow-Origin": "*", "Content-Length": String(size)]
            #if targetEnvironment(macCatalyst)
            // WebKit needs a network process on Mac. Keep all viewer resources local.
            if mime == "text/html" {
                headers["Content-Security-Policy"] = [
                    "default-src orbit-local: blob: data:",
                    "script-src orbit-local: blob: 'wasm-unsafe-eval'",
                    "style-src orbit-local: 'unsafe-inline'",
                    "object-src 'none'", "base-uri 'none'", "form-action 'none'"
                ].joined(separator: "; ")
            }
            #endif
            return HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers)
        }

        func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
    }
}
