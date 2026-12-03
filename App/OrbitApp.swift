import SwiftUI

@main
struct OrbitApp: App {
    @State private var library = Library()
    @State private var router = Router()
    @AppStorage("darkTheme") private var darkTheme = false

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environment(library)
                .environment(router)
                // Light by default, dark as a choice in Settings; never the system's (the family's rule).
                .preferredColorScheme(darkTheme ? .dark : .light)
                .onOpenURL { url in router.open(url, into: library) }
        }
    }
}
