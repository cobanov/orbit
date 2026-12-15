# orbit

A clean, free 3D model viewer for iPhone, iPad, Mac and Windows. Open a `.glb`, `.gltf`, `.obj` or `.stl` file, turn it in
soft studio light and play its animations. No account, no ads, no tracking: your files stay on your device.

<p align="center"><img src="www/img/robot.jpg" width="260" alt="orbit on iPhone"> &nbsp; <img src="www/img/windows.png" width="520" alt="orbit on Windows"></p>

- **Open from anywhere:** Files, AirDrop, any app's share button; on a computer, double-click, drag and drop or
  File › Open.
- **Turn it in your hand:** drag to orbit, pinch or scroll to zoom, pan, reset.
- **Play its animations:** pick one clip or several to play in turn, scrub, change speed, loop.
- **See how it's made:** triangles, materials, bones, clips and extensions, wireframe and skeleton views.
- **Formats:** glTF 2.0 (`.glb`, and `.gltf` with embedded data; on Windows and the web also with its `.bin` and
  textures beside it), Wavefront OBJ (triangle and convex polygon geometry only, no MTL or textures), STL (binary and text). The Windows and web viewer also reads Draco, meshopt and KTX2.

Website: [orbit.cobanov.dev](https://orbit.cobanov.dev) · Try it in the browser: [orbit.cobanov.dev/app](https://orbit.cobanov.dev/app/)
· Windows: [latest release](https://github.com/cobanov/orbit/releases/latest)

## What's here

| Folder | What |
| --- | --- |
| `App/`, `Sources/`, `Tests/` | The iPhone, iPad and Mac app: SwiftUI, SceneKit and [GLTFKit2](https://github.com/warrenm/GLTFKit2). Project file from `project.yml` ([XcodeGen](https://github.com/yonaskolb/XcodeGen)). iOS 26+. |
| `desktop/` | The Windows app and the web version: [three.js](https://threejs.org) in a [Tauri](https://tauri.app) window. |
| `showcase/` | Interactive home page preview with the orbit viewer and MIT-licensed Stageshow components. |
| `www/` | The website, a Cloudflare Worker serving static files. |
| `tools/` | App Store scripts: listing, screenshots, TestFlight uploads. |

## Build

**iPhone, iPad, Mac**

```bash
xcodegen generate && open Orbit.xcodeproj
```

**Windows (and the web)**

```bash
cd desktop && npm install
npm run dev          # in the browser at http://localhost:5183
npx tauri dev        # in a window
npx tauri build      # installers in src-tauri/target/release/bundle
```

Every push to `desktop/` builds the Windows installers on GitHub Actions (`.github/workflows/windows.yml`).

**Website**

From the repository root, build the viewer and home page preview, then serve the site locally.

```bash
(cd desktop && npm ci && npm run build)
mkdir -p www/app && cp -R desktop/dist/. www/app/
(cd showcase && npm ci && npm run build)
python3 -m http.server 5199 --directory www
```

Cloudflare resolves the extensionless support and privacy links in production.

## License

MIT, see [LICENSE](LICENSE). The sample robot is orbit's own. three.js, GLTFKit2 and Tauri are MIT licensed.
