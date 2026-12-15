// What differs between the Windows app (Tauri) and a browser: files opened from Explorer, saving a snapshot,
// opening a link.

export const isTauri = typeof window !== "undefined" && "__TAURI_INTERNALS__" in window;
export const isMac = /Mac/.test(navigator.platform);

const dirOf = (path) => path.replace(/[\\/][^\\/]*$/, "");
const join = (dir, rel) => `${dir}${dir.includes("\\") ? "\\" : "/"}${rel.replace(/\//g, dir.includes("\\") ? "\\" : "/")}`;

/** Reads a file Explorer handed to orbit, with the .bin and images a .gltf points to beside it. */
async function readOpened(path) {
  const { invoke } = await import("@tauri-apps/api/core");
  const read = async (p) => new Uint8Array(await invoke("read_file", { path: p }));
  const name = path.split(/[\\/]/).pop();
  const bytes = await read(path);
  const files = [{ name, blob: new Blob([bytes]) }];
  if (name.toLowerCase().endsWith(".gltf")) {
    try {
      const json = JSON.parse(new TextDecoder().decode(bytes));
      const uris = [...(json.buffers || []), ...(json.images || [])]
        .map((e) => e.uri).filter((u) => u && !u.startsWith("data:"));
      for (const uri of new Set(uris)) {
        const rel = decodeURIComponent(uri);
        try { files.push({ name: rel, blob: new Blob([await read(join(dirOf(path), rel))]) }); } catch { /* reported by the loader */ }
      }
    } catch { /* not JSON: the loader says so */ }
  }
  if (/\.obj$/i.test(name)) {
    const sidecar = async pathName => {
      const rel = pathName.trim().replaceAll("\\", "/");
      if (/^(\/|[a-z]+:)/i.test(rel) || rel.split("/").includes("..") || files.length > 256) return;
      if (files.some(f => f.name === rel)) return;
      try {
        const blob = new Blob([await read(join(dirOf(path),rel))]);
        files.push({name:rel,blob});
        return blob;
      } catch { /* A standalone OBJ can still be shown without materials. */ }
    };
    for (const [,lib] of new TextDecoder().decode(bytes).matchAll(/^\s*mtllib[ \t]+(.+\.mtl)\s*$/gmi)) {
      const mtl = await sidecar(lib);
      if (!mtl) continue;
      const folder = lib.replace(/[^\\/]+$/,"");
      for (const [,map] of (await mtl.text()).matchAll(/^\s*(?:map_\w+|bump|norm)[ \t]+(.+)$/gmi)) {
        const path = map.replace(/-(?:s|o)\s+[-.\d]+\s+[-.\d]+\s+[-.\d]+\s+|-bm\s+[-.\d]+\s+/g,"");
        if (/\.(png|jpe?g|bmp|webp)$/i.test(path.trim())) await sidecar(folder + path);
      }
    }
  }
  return files;
}

/**
 * Calls `open(files)` for the file orbit was started with (a double-click in Explorer) and for every file opened
 * while it runs (a second double-click lands in this window, not a new one).
 */
export async function listenForOpenedFiles(open) {
  if (!isTauri) return;
  const { invoke } = await import("@tauri-apps/api/core");
  const { listen } = await import("@tauri-apps/api/event");
  await listen("open-paths", async (event) => {
    for (const path of event.payload) open(await readOpened(path));
  });
  const paths = await invoke("launch_paths");
  for (const path of paths) open(await readOpened(path));
}

export async function saveImage(blob, suggested) {
  if (window.OrbitAndroid || window.orbitFiles) {
    const reader = new FileReader();
    reader.onload = () => {
      const data = reader.result.split(",")[1];
      if (window.OrbitAndroid) window.OrbitAndroid.save(data);
      else window.webkit.messageHandlers.snapshot.postMessage(data);
    };
    reader.readAsDataURL(blob);
    return;
  }
  if (isTauri) {
    const { save } = await import("@tauri-apps/plugin-dialog");
    const { writeFile } = await import("@tauri-apps/plugin-fs");
    const path = await save({ defaultPath: suggested, filters: [{ name: "PNG Image", extensions: ["png"] }] });
    if (path) await writeFile(path, new Uint8Array(await blob.arrayBuffer()));
    return;
  }
  const a = document.createElement("a");
  a.href = URL.createObjectURL(blob);
  a.download = suggested;
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 10_000);
}

export async function openLink(url) {
  if (isTauri) {
    const { openUrl } = await import("@tauri-apps/plugin-opener");
    await openUrl(url);
  } else {
    if (window.OrbitAndroid) window.location.assign(url);
    else window.open(url, "_blank", "noopener");
  }
}
