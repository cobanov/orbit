//! orbit for Windows: a window around the web viewer, plus what a browser can't do. It hands over the files
//! Explorer opens with orbit (on launch, and later ones land in the running window), and reads them and the
//! files a .gltf points to beside them.

use std::collections::HashSet;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use tauri::{Emitter, Manager, State};

/// What the viewer may read: model files and the buffers and images a .gltf uses.
const READABLE: &[&str] = &["glb", "gltf", "obj", "stl", "usdz", "3mf", "ply", "drc", "fbx", "step", "stp", "iges", "igs", "zip", "mtl", "bmp", "bin", "png", "jpg", "jpeg", "webp", "ktx2"];
const MODELS: &[&str] = &["glb", "gltf", "obj", "stl", "usdz", "3mf", "ply", "drc", "fbx", "step", "stp", "iges", "igs", "zip"];

/// Folders of files the user opened with orbit. Only files in these folders can be read.
#[derive(Default)]
struct Opened(Mutex<HashSet<PathBuf>>);

fn extension(path: &Path) -> String {
    path.extension().and_then(|e| e.to_str()).unwrap_or("").to_ascii_lowercase()
}

/// The model files among command-line arguments (Explorer passes the file it opens), remembering their folders.
fn model_paths(args: impl IntoIterator<Item = String>, cwd: Option<&Path>, opened: &Opened) -> Vec<String> {
    let mut out = Vec::new();
    for arg in args {
        if arg.starts_with('-') {
            continue;
        }
        let mut path = PathBuf::from(&arg);
        if path.is_relative() {
            if let Some(cwd) = cwd {
                path = cwd.join(path);
            }
        }
        if !path.is_file() || !MODELS.contains(&extension(&path).as_str()) {
            continue;
        }
        let Ok(path) = path.canonicalize() else { continue };
        if let Some(dir) = path.parent() {
            opened.0.lock().unwrap().insert(dir.to_path_buf());
        }
        out.push(path.to_string_lossy().into_owned());
    }
    out
}

#[tauri::command]
fn launch_paths(opened: State<Opened>) -> Vec<String> {
    let cwd = std::env::current_dir().ok();
    model_paths(std::env::args().skip(1), cwd.as_deref(), &opened)
}

#[tauri::command]
fn read_file(path: String, opened: State<Opened>) -> Result<tauri::ipc::Response, String> {
    let path = PathBuf::from(path).canonicalize().map_err(|e| e.to_string())?;
    if !READABLE.contains(&extension(&path).as_str()) {
        return Err("orbit reads only 3D model files and their textures.".into());
    }
    let allowed = opened.0.lock().unwrap().iter().any(|dir| path.starts_with(dir));
    if !allowed {
        return Err("orbit can only read files beside the model you opened.".into());
    }
    std::fs::read(&path).map(tauri::ipc::Response::new).map_err(|e| e.to_string())
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    #[allow(unused_mut)]
    let mut builder = tauri::Builder::default();
    #[cfg(any(windows, target_os = "linux"))]
    {
        // A second double-click in Explorer opens the file in the window that is already there.
        builder = builder.plugin(tauri_plugin_single_instance::init(|app, args, cwd| {
            let paths = model_paths(args.into_iter().skip(1), Some(Path::new(&cwd)), &app.state::<Opened>());
            if let Some(window) = app.get_webview_window("main") {
                let _ = window.unminimize();
                let _ = window.set_focus();
            }
            if !paths.is_empty() {
                let _ = app.emit("open-paths", paths);
            }
        }));
    }
    builder
        .manage(Opened::default())
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_fs::init())
        .plugin(tauri_plugin_opener::init())
        .invoke_handler(tauri::generate_handler![launch_paths, read_file])
        .build(tauri::generate_context!())
        .expect("error while building orbit")
        .run(|_app, _event| {
            // macOS hands files over as events rather than arguments (only used when trying it out on a Mac).
            #[cfg(target_os = "macos")]
            if let tauri::RunEvent::Opened { urls } = _event {
                let opened = _app.state::<Opened>();
                let args = urls.iter().filter_map(|u| u.to_file_path().ok()).map(|p| p.to_string_lossy().into_owned());
                let paths = model_paths(args, None, &opened);
                if !paths.is_empty() {
                    let _ = _app.emit("open-paths", paths);
                }
            }
        });
}
