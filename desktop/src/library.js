// Every model opened in orbit is kept here (IndexedDB), so it opens again in a click even after the original moves.
// An entry holds all the files it was opened with: a .gltf with its .bin and images opens again whole.

const DB = "orbit";
const STORE = "models";
const KEEP = 40;
const MAX_BYTES = 400 * 1024 * 1024;

function open() {
  return new Promise((resolve, reject) => {
    const request = indexedDB.open(DB, 1);
    request.onupgradeneeded = () => request.result.createObjectStore(STORE, { keyPath: "id" });
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
  });
}

async function tx(mode, run) {
  const db = await open();
  return new Promise((resolve, reject) => {
    const t = db.transaction(STORE, mode);
    const result = run(t.objectStore(STORE));
    t.oncomplete = () => resolve(result?.result ?? result);
    t.onerror = () => reject(t.error);
  });
}

/** Recent models, newest first, without their files. */
export async function list() {
  const all = await tx("readonly", (s) => s.getAll());
  return all.map(({ files, ...item }) => item).sort((a, b) => b.openedAt - a.openedAt);
}

export async function files(id) {
  const item = await tx("readonly", (s) => s.get(id));
  return item?.files ?? null;
}

/**
 * Keeps the files opened together. The same main file (name and size) opened again replaces the old entry rather
 * than adding a second one, with the new bytes: a re-export of the same name is the new version.
 */
export async function add(name, main, files) {
  const size = files.reduce((n, f) => n + f.blob.size, 0);
  const all = await tx("readonly", (s) => s.getAll());
  const same = all.find((i) => i.fileName === main.name && i.size === size);
  const item = {
    id: same?.id ?? crypto.randomUUID(),
    name,
    fileName: main.name,
    size,
    openedAt: Date.now(),
    thumbnail: null,
    // Too big to keep: listed, but opening it again asks for the file.
    files: size <= MAX_BYTES ? files.map((f) => ({ name: f.name, blob: f.blob })) : null,
  };
  await tx("readwrite", (s) => s.put(item));
  const old = all.filter((i) => i.id !== item.id).sort((a, b) => b.openedAt - a.openedAt).slice(KEEP - 1);
  if (old.length) await tx("readwrite", (s) => old.forEach((i) => s.delete(i.id)));
  return item;
}

async function update(id, change) {
  await tx("readwrite", (s) => {
    const get = s.get(id);
    get.onsuccess = () => { if (get.result) s.put({ ...get.result, ...change }); };
  });
}

export const touch = (id) => update(id, { openedAt: Date.now() });
export const setThumbnail = (id, thumbnail) => update(id, { thumbnail });
export const remove = (id) => tx("readwrite", (s) => s.delete(id));
export const clear = () => tx("readwrite", (s) => s.clear());
