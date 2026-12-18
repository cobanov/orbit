export const MODEL_EXTENSIONS = ["glb", "gltf", "obj", "stl", "zip", "usdz", "3mf", "ply", "drc", "fbx", "step", "stp", "iges", "igs"];
const companions = ["mtl", "bin", "png", "jpg", "jpeg", "webp", "ktx2", "bmp"];
export const ACCEPT = [...MODEL_EXTENSIONS, ...companions].map(x => "." + x).join(",");

export function modelSelection(files) {
  const main = mainFile(files);
  if (!main) return [];
  if (["zip", "stl", "usdz", "3mf", "ply", "drc", "step", "stp", "iges", "igs"].includes(extensionOf(main.name))) return [main];
  return [main, ...files.filter(f => companions.includes(extensionOf(f.name)))];
}

export const extensionOf = (name) => (name.split(".").pop() || "").toLowerCase();
/** A file to read: a name (maybe with folders, as in "scene/textures/a.png") and its bytes. */
export function mainFile(files) {
  return files.find((f) => MODEL_EXTENSIONS.includes(extensionOf(f.name)));
}

// A dropped folder is opened whole, so a .gltf finds its .bin and textures.
async function readEntry(entry, path = "") {
  if (entry.isFile) {
    const file = await new Promise((res, rej) => entry.file(res, rej));
    return [{ name: path + file.name, blob: file }];
  }
  if (!entry.isDirectory) return [];
  const reader = entry.createReader();
  const out = [];
  for (;;) {
    const batch = await new Promise((res, rej) => reader.readEntries(res, rej));
    if (!batch.length) break;
    for (const child of batch) out.push(...(await readEntry(child, `${path}${entry.name}/`)));
  }
  return out;
}

// Capture directory entries before yielding. DataTransfer expires when the drop event returns.
export function bindDrop(receive, error) {
  let depth = 0;
  const reset = () => { depth = 0; document.body.classList.remove("dropping"); };
  window.addEventListener("dragenter", e => {
    if (!e.dataTransfer?.types.includes("Files")) return;
    e.preventDefault();
    depth++;
    document.body.classList.add("dropping");
  });
  window.addEventListener("dragleave", () => { if (--depth <= 0) reset(); });
  window.addEventListener("dragend", reset);
  window.addEventListener("blur", reset);
  window.addEventListener("dragover", e => {
    e.preventDefault();
    if (e.dataTransfer) e.dataTransfer.dropEffect = "copy";
  });
  window.addEventListener("drop", async e => {
    e.preventDefault();
    reset();
    try {
      const entries = [...(e.dataTransfer?.items || [])].filter(i => i.kind === "file")
        .map(i => ({ entry:i.webkitGetAsEntry?.(), file:i.getAsFile() }));
      const files = [];
      if (!entries.length) for (const blob of e.dataTransfer?.files || []) files.push({name:blob.name, blob});
      for (const {entry,file} of entries) {
        if (entry?.isDirectory) files.push(...await readEntry(entry));
        else if (file) files.push({ name:file.name, blob:file });
        else if (entry) files.push(...await readEntry(entry));
      }
      if (files.length) await receive(files);
      else error();
    } catch { error(); }
  });
}
