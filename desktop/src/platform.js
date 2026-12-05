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
    window.open(url, "_blank", "noopener");
  }
}
