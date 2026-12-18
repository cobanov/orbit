import { bindDrop, modelSelection } from "./files.js";

import "./style.css";
import { Viewer } from "./viewer.js";
import { ACCEPT, LoadError, mainFile } from "./loaders.js";
import * as library from "./library.js";
import { isMac, isTauri, listenForOpenedFiles, openLink, saveImage } from "./platform.js";

const locale = "en-US";
// A private window may block storage. The viewer still works in memory.
const settings = {
  read(key) { try { return localStorage.getItem(key); } catch { return null; } },
  write(key, value) { try { localStorage.setItem(key, value); } catch { /* private session */ } },
};

// MARK: Little helpers

const icons = {
  fit: '<path d="M3 7V5a2 2 0 0 1 2-2h2"></path><path d="M17 3h2a2 2 0 0 1 2 2v2"></path><path d="M21 17v2a2 2 0 0 1-2 2h-2"></path><path d="M7 21H5a2 2 0 0 1-2-2v-2"></path>',
  rotate: '<path d="M16.466 7.5C15.643 4.237 13.952 2 12 2 9.239 2 7 6.477 7 12s2.239 10 5 10c.342 0 .677-.069 1-.2"></path><path d="m15.194 13.707 3.814 1.86-1.86 3.814"></path><path d="M19 15.57c-1.804.885-4.274 1.43-7 1.43-5.523 0-10-2.239-10-5s4.477-5 10-5c4.838 0 8.873 1.718 9.8 4"></path>',
  camera: '<path d="M14.5 4h-5L7 7H4a2 2 0 0 0-2 2v9a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2V9a2 2 0 0 0-2-2h-3l-2.5-3z"></path><circle cx="12" cy="13" r="3"></circle>',
  angle: '<path d="M21 8a2 2 0 0 0-1-1.73l-7-4a2 2 0 0 0-2 0l-7 4A2 2 0 0 0 3 8v8a2 2 0 0 0 1 1.73l7 4a2 2 0 0 0 2 0l7-4A2 2 0 0 0 21 16Z"></path><path d="m3.3 7 8.7 5 8.7-5"></path><path d="M12 22V12"></path>',
  info: '<rect width="18" height="18" x="3" y="3" rx="2"></rect><path d="M15 3v18"></path>',
  folder: '<path d="m6 14 1.5-2.9A2 2 0 0 1 9.24 10H20a2 2 0 0 1 1.94 2.5l-1.54 6a2 2 0 0 1-1.95 1.5H4a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h3.9a2 2 0 0 1 1.69.9l.81 1.2a2 2 0 0 0 1.67.9H18a2 2 0 0 1 2 2v2"></path>',
  more: '<circle cx="12" cy="12" r="1"></circle><circle cx="19" cy="12" r="1"></circle><circle cx="5" cy="12" r="1"></circle>',
  gear: '<path d="M20 7h-9"></path><path d="M14 17H5"></path><circle cx="17" cy="17" r="3"></circle><circle cx="7" cy="7" r="3"></circle>',
  back: '<path d="M15 5l-7 7 7 7"/>',
  cube: '<path d="M12 3l8 4.5v9L12 21l-8-4.5v-9L12 3z"/><path d="M12 12l8-4.5M12 12v9M12 12L4 7.5"/>',
  close: '<path d="M6 6l12 12M18 6L6 18"/>',
  check: '<path d="M5 12.5l4.5 4.5L19 7.5"/>',
  play: '<path d="M7 4.5v15l13-7.5z"/>',
  pause: '<rect x="6" y="4.5" width="4" height="15" rx="1"/><rect x="14" y="4.5" width="4" height="15" rx="1"/>',
  repeat: '<path d="M17 2l3 3-3 3"/><path d="M4 11V9a4 4 0 0 1 4-4h12"/><path d="M7 22l-3-3 3-3"/><path d="M20 13v2a4 4 0 0 1-4 4H4"/>',
  chevron: '<path d="M7 10l5 5 5-5"/>',
};
const icon = (name, fill = false) =>
  `<svg class="icon${fill ? " fill" : ""}" viewBox="0 0 24 24" aria-hidden="true">${icons[name]}</svg>`;
const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
const $ = (sel, root = document) => root.querySelector(sel);
const h = (html) => { const t = document.createElement("template"); t.innerHTML = html.trim(); return t.content.firstElementChild; };
const mod = isMac ? "⌘" : "Ctrl+";

const format = {
  bytes(n) {
    if (n < 1024) return `${n} bytes`;
    const units = ["KB", "MB", "GB"];
    let v = n / 1024, i = 0;
    while (v >= 1000 && i < units.length - 1) { v /= 1024; i++; }
    return `${v >= 100 ? v.toFixed(0) : v.toFixed(1)} ${units[i]}`;
  },
  seconds: (v) => v.toFixed(1),
  day(ms) {
    const d = new Date(ms), now = new Date();
    const start = (x) => new Date(x.getFullYear(), x.getMonth(), x.getDate()).getTime();
    const days = Math.round((start(now) - start(d)) / 86400000);
    if (days === 0) return "Today";
    if (days === 1) return "Yesterday";
    if (days < 7) return d.toLocaleDateString(locale, { weekday: "long" });
    if (d.getFullYear() === now.getFullYear()) return d.toLocaleDateString(locale, { weekday: "short", month: "short", day: "numeric" });
    return d.toLocaleDateString(locale, { month: "short", day: "numeric", year: "numeric" });
  },
  dimensions(size) {
    const largest = Math.max(size.x, size.y, size.z);
    const [scale, unit] = largest >= 1 ? [1, "m"] : largest >= 0.01 ? [100, "cm"] : [1000, "mm"];
    const n = (v) => { const x = v * scale; return x >= 100 ? x.toFixed(0) : x >= 10 ? x.toFixed(1) : x.toFixed(2); };
    return `${n(size.x)} × ${n(size.y)} × ${n(size.z)} ${unit}`;
  },
  speed: (s) => `${+s.toFixed(2)}×`,
};

function toast(message) {
  const el = h(`<div class="toast glass">${esc(message)}</div>`);
  document.body.append(el);
  setTimeout(() => el.remove(), 4500);
}

// MARK: Theme

const root = document.documentElement;
let dark = window.orbitDark ?? (settings.read("darkTheme") !== "0");
function applyTheme() {
  root.classList.toggle("dark", dark);
  if (isTauri) import("@tauri-apps/api/window").then(({ getCurrentWindow }) => getCurrentWindow().setTheme(dark ? "dark" : "light")).catch(() => {});
}
const backdrop = () => {
  const css = getComputedStyle(root);
  return [css.getPropertyValue("--backdrop-top").trim(), css.getPropertyValue("--backdrop-bottom").trim()];
};
applyTheme();

// MARK: Screens

const app = $("#app");
app.innerHTML = `
  <div class="home">
    <div class="wrap">
      <header>
        <img src="mark.svg" alt="" />
        <h1>Orbit</h1>
        <button class="round" data-act="settings" title="Settings (${mod},)" aria-label="Settings">${icon("gear")}</button>
      </header>
      <button class="open" data-act="pick">
        <b>${icon("folder")} Open Model <kbd>${mod}O</kbd></b>
        <span>Drop a model with its textures, or a ZIP.</span>
      </button>
      <h2 class="recent-title" hidden>Recent</h2>
      <div class="grid recent-models"></div>
      <h2>Sample models</h2>
      <div class="grid samples"></div>
    </div>
  </div>
  <div class="viewer hidden">
    <div class="viewport"><canvas tabindex="0" aria-label="3D view: drag to turn, scroll to zoom, right-drag or Shift-drag to pan"></canvas></div>
    <div class="status" role="status"></div>
    <div class="topbar">
      <button class="back" data-act="home" title="Back (Esc)" aria-label="Back">${icon("back")}</button>
      <div class="document"><div class="title"></div><small></small></div>
      <div class="surfaces" role="group" aria-label="Shading">
        ${["Material","Clay","Wireframe"].map(mode=>`<button data-mode="${mode}">${mode}</button>`).join("")}
      </div>
      <div class="group hidden">
        <button data-act="snapshot" title="Snapshot (${mod}S)" aria-label="Snapshot">${icon("camera")}</button>
        <button data-act="info" title="Info (I)" aria-label="Info">${icon("info")}</button>
        <button data-act="more" aria-label="More">${icon("more")}</button>
      </div>
    </div>
    <div class="tools glass">
      <button data-act="angle" aria-haspopup="menu" aria-label="Camera angle" title="Camera angle">${icon("angle")}</button>
      <button data-act="fit" aria-label="Reset View" title="Reset View (R)">${icon("fit")}</button>
      <button data-act="rotate" aria-label="Auto-Rotate" title="Auto-Rotate (A)">${icon("rotate")}</button>
    </div>
    <div class="animbar glass hidden"></div>
    <aside inert class="sheet glass" aria-label="Info"></aside>
  </div>
  <div class="drop-veil"><div>Drop to open in orbit</div></div>
  <input type="file" class="hidden" multiple accept="${ACCEPT}" />
`;
const home = $(".home"), viewerEl = $(".viewer"), canvas = $("canvas", viewerEl), status = $(".status"), sheet = $(".sheet");
const animbar = $(".animbar"), title = $(".title"), group = $(".topbar .group"), input = $("input[type=file]");

let viewer = null;
let current = null; // { id, name }
let loadToken = 0;
let selection = 0;

// MARK: Home

let catalog;
function samples() {
  catalog ??= fetch("samples.json").then(response => response.json())
    .then(rows => rows.map(row => ({ ...row, id: "sample", sample: true })))
    .catch(() => { catalog = null; toast("Sample models are unavailable."); return []; });
  return catalog;
}

async function renderHome() {
  const grid = $(".recent-models", home);
  let items = [];
  try { items = await library.list(); } catch { /* storage off: the sample still opens */ }
  const modelCard = (item) => {
    const meta = item.sample ? item.detail : `${format.bytes(item.size)} · ${format.day(item.openedAt)}`;
    const thumb = item.thumbnail;
    const card = h(`
      <button class="card" title="${esc(item.fileName || item.name)}">
        <div class="thumb">${thumb ? `<img src="${esc(thumb)}" alt="" draggable="false" />` : icon("cube")}</div>
        <div class="meta"><b>${esc(item.name)}</b><small>${esc(meta)}</small></div>
        ${item.sample ? "" : `<span class="remove" role="button" tabindex="0" aria-label="Remove from Recent" title="Remove from Recent">${icon("close")}</span>`}
      </button>`);
    card.addEventListener("click", (e) => {
      if (e.target.closest(".remove")) { e.stopPropagation(); library.remove(item.id).then(renderHome); return; }
      openItem(item);
    });
    return card;
  };
  $(".recent-title", home).hidden = items.length === 0;
  grid.replaceChildren(...items.map(modelCard));
  $(".samples", home).replaceChildren(...(await samples()).map(modelCard));
}

async function openItem(item) {
  const request = ++selection;
  if (item.sample) {
    const name = item.file.split("/").pop();
    try {
      const response = await fetch(item.file);
      if (!response.ok) throw Error();
      const blob = await response.blob();
      if (request === selection) return show([{ name, blob }], item);
      return;
    } catch { return toast("The file could not be read."); }
  }
  const files = await library.files(item.id);
  if (request !== selection) return;
  if (!files) { toast("This model was too big to keep. Open the file again."); return pick(); }
  library.touch(item.id);
  show(files, { id: item.id, name: item.name });
}

function pick() { input.value = ""; input.click(); }
input.addEventListener("change", () => openFiles([...input.files].map((f) => ({ name: f.name, blob: f }))));

/** Files chosen, dropped or handed over by Explorer: kept in Recent, then shown. */
async function openFiles(files, request = ++selection, inMemory = false) {
  files = modelSelection(files);
  const main = files[0];
  if (!main) { toast("Choose a supported model file or ZIP."); return; }
  const name = main.name.split(/[\\/]/).pop().replace(/\.[^.]+$/, "") || main.name;
  let item = null;
  if (!inMemory) {
    try { item = await library.add(name, main, files); } catch { /* storage full or off */ }
  }
  if (request !== selection) return;
  if (!item) toast("Opened in memory. This model won't be saved in Recent.");
  show(files, { id: item?.id ?? null, name });
}

// MARK: Viewer

async function show(files, info) {
  closeMenus();
  current = info;
  home.classList.add("hidden");
  viewerEl.classList.remove("hidden");
  title.textContent = info.name;
  $(".document small").textContent = "";
  document.title = `${info.name} – Orbit`;
  group.classList.add("hidden");
  animbar.classList.add("hidden");
  closeInfo();
  canvas.classList.remove("shown");
  status.innerHTML = `<div class="box"><div class="spinner"></div><p>Loading</p></div>`;
  const token = ++loadToken;
  try {
    if (!viewer) {
      viewer = new Viewer(canvas);
      window.orbitViewer = viewer; // for checks from the console
      viewer.addEventListener("options", syncTools);
      viewer.addEventListener("time", updateTime);
      viewer.addEventListener("clipchange", updateClip);
      viewer.addEventListener("queue", updateClip);
      viewer.addEventListener("playing", updatePlaying);
    }
    await viewer.load(files, (f) => { if (token === loadToken) $("p", status).textContent = `Loading ${Math.round(f * 100)}%`; });
  } catch (error) {
    if (token !== loadToken) return;
    viewer?.clear();
    const message = error instanceof LoadError ? error.message : error?.message || "The file could not be read.";
    status.innerHTML = `<div class="box"><h3>Couldn't Open the Model</h3><p>${esc(message)}</p></div>`;
    return;
  }
  if (token !== loadToken) return;
  status.innerHTML = "";
  group.classList.remove("hidden");
  const stats = viewer.stats;
  const metric = stats.triangles ? "tris" : "Vertices";
  $(".document small").textContent = `${stats.format}  ·  ${(stats.triangles || stats.vertices).toLocaleString(locale)} ${metric}`;
  canvas.classList.add("shown");
  syncTools();
  buildAnimbar();
  layoutBand();
  viewer.frameModel(true);
  canvas.focus({ preventScroll: true });
  if (info.id && info.id !== "sample") {
    // A picture for Recent once the model has faded in.
    setTimeout(() => { if (token === loadToken && viewer.model) library.setThumbnail(info.id, viewer.thumbnail(backdrop())).catch(() => {}); }, 700);
  }
}

function goHome() {
  if (window.orbitFiles) return window.webkit.messageHandlers.closeViewer.postMessage(null);
  if (viewerEl.classList.contains("hidden")) return;
  loadToken++;
  selection++;
  closeMenus();
  viewer?.clear();
  viewerEl.classList.add("hidden");
  home.classList.remove("hidden");
  document.title = "Orbit";
  current = null;
  renderHome();
}

/** The part of the view left between the top bar and the animation bar. */
function layoutBand() {
  if (!viewer) return;
  const top = $(".topbar").offsetHeight + 12;
  const bottom = animbar.classList.contains("hidden") ? 16 : animbar.offsetHeight + 28;
  viewer.setBand(top, bottom);
}
window.addEventListener("resize", layoutBand);

// MARK: Animation bar

function syncTools() {
  for (const button of viewerEl.querySelectorAll("[data-mode]")) {
    button.setAttribute("aria-pressed", String(button.dataset.mode === viewer.mode));
    button.disabled = button.dataset.mode !== "Material" && !viewer.originals.size;
  }
  $("[data-act=rotate]").setAttribute("aria-pressed", String(viewer.autoRotate));
}

function buildAnimbar() {
  lastLabel = "";
  const clips = viewer.clips;
  if (!clips.length) { animbar.classList.add("hidden"); return; }
  animbar.innerHTML = `
    <div class="row">
      <button class="play" aria-label="Pause" title="Play/Pause (Space)">${icon("pause", true)}</button>
      <div class="timeline" role="slider" aria-label="Time" tabindex="0"><div class="track"></div><div class="head"></div></div>
    </div>
    <div class="row lower">
      ${clips.length > 1
        ? `<button class="clipname" aria-label="Animations"><span></span><span class="place"></span>${icon("chevron")}</button>`
        : `<div class="clipname"><span></span></div>`}
      <span class="time"></span>
      <span class="spacer"></span>
      <button class="speed" aria-label="Speed" title="Speed"></button>
      <button class="loop" aria-label="Loop" title="Loop"></button>
    </div>`;
  animbar.classList.remove("hidden");
  $(".play", animbar).onclick = () => viewer.togglePlay();
  $(".loop", animbar).innerHTML = icon("repeat");
  $(".loop", animbar).onclick = () => { viewer.loops = !viewer.loops; updateLoop(); };
  $(".speed", animbar).onclick = (e) => speedMenu(e.currentTarget);
  $("button.clipname", animbar)?.addEventListener("click", (e) => clipMenu(e.currentTarget));
  wireTimeline($(".timeline", animbar));
  updateClip();
  updatePlaying();
  updateLoop();
  $(".speed", animbar).textContent = format.speed(viewer.speed);
}

function updateClip() {
  if (!viewer?.clips.length || animbar.classList.contains("hidden")) return;
  const name = $(".clipname span", animbar);
  name.textContent = viewer.clip.name;
  const place = $(".clipname .place", animbar);
  if (place) place.textContent = viewer.queue.length > 1 ? `${viewer.queue.indexOf(viewer.clipIndex) + 1}/${viewer.queue.length}` : "";
  // One segment per chosen clip, as long as the clip.
  const track = $(".timeline .track", animbar);
  const total = viewer.runDuration || 1;
  track.replaceChildren(...viewer.queue.map((i) => {
    const seg = h(`<div class="seg"><i></i></div>`);
    seg.style.flex = `${Math.max(viewer.clips[i].duration / total, 0.001)} 1 0`;
    seg.dataset.clip = i;
    return seg;
  }));
  updateTime();
}

let lastLabel = "";
function updateTime() {
  if (!viewer?.clips.length || animbar.classList.contains("hidden")) return;
  const segs = animbar.querySelectorAll(".seg");
  const at = viewer.queue.indexOf(viewer.clipIndex);
  segs.forEach((seg, k) => {
    const d = viewer.clips[viewer.queue[k]].duration;
    const fill = k < at ? 1 : k > at ? 0 : d > 0 ? viewer.time / d : 1;
    seg.firstChild.style.width = `${Math.min(fill, 1) * 100}%`;
  });
  const seg = segs[at];
  if (seg) {
    const track = seg.parentElement.getBoundingClientRect(), r = seg.getBoundingClientRect();
    const d = viewer.clip.duration;
    const x = r.left - track.left + (d > 0 ? Math.min(viewer.time / d, 1) : 1) * r.width;
    $(".timeline .head", animbar).style.left = `${x + (track.left - seg.parentElement.parentElement.getBoundingClientRect().left)}px`;
  }
  const label = `${format.seconds(viewer.runTime)} / ${format.seconds(viewer.runDuration)} s`;
  if (label !== lastLabel) {
    $(".time", animbar).textContent = label;
    $(".timeline", animbar).setAttribute("aria-valuenow", String(Math.round(100 * viewer.runTime / (viewer.runDuration || 1))));
    lastLabel = label;
  }
}

function updatePlaying() {
  const play = $(".play", animbar);
  if (!play) return;
  play.innerHTML = icon(viewer.playing ? "pause" : "play", true);
  play.setAttribute("aria-label", viewer.playing ? "Pause" : "Play");
}

function updateLoop() {
  const loop = $(".loop", animbar);
  loop.classList.toggle("on", viewer.loops);
  loop.setAttribute("aria-label", viewer.loops ? "Loop On" : "Loop Off");
}

/** Drag or click anywhere on the line; it moves between clips as it crosses them. */
function wireTimeline(el) {
  let wasPlaying = false;
  const seek = (clientX) => {
    const segs = [...el.querySelectorAll(".seg")];
    let t = 0;
    for (const seg of segs) {
      const r = seg.getBoundingClientRect();
      const d = viewer.clips[+seg.dataset.clip].duration;
      if (clientX <= r.right + 1.5 || seg === segs[segs.length - 1]) {
        t += Math.min(Math.max((clientX - r.left) / r.width, 0), 1) * d;
        break;
      }
      t += d;
    }
    const before = viewer.clipIndex;
    viewer.seekRun(t);
    if (viewer.clipIndex !== before) navigator.vibrate?.(8);
  };
  el.addEventListener("pointerdown", (e) => {
    el.setPointerCapture(e.pointerId);
    el.classList.add("active");
    wasPlaying = viewer.playing;
    viewer.pause();
    seek(e.clientX);
  });
  el.addEventListener("pointermove", (e) => { if (el.hasPointerCapture(e.pointerId)) seek(e.clientX); });
  const end = (e) => {
    if (!el.hasPointerCapture(e.pointerId)) return;
    el.releasePointerCapture(e.pointerId);
    el.classList.remove("active");
    if (wasPlaying) viewer.play();
  };
  el.addEventListener("pointerup", end);
  el.addEventListener("pointercancel", end);
  el.addEventListener("keydown", (e) => {
    if (e.key !== "ArrowLeft" && e.key !== "ArrowRight") return;
    e.preventDefault();
    viewer.seekRun(viewer.runTime + (e.key === "ArrowRight" ? 1 : -1) * (e.shiftKey ? 1 : 0.1));
  });
}

// MARK: Menus

function closeMenus() {
  const anchor = $("[data-menu-open]");
  if (anchor) {
    delete anchor.dataset.menuOpen;
    anchor.setAttribute("aria-expanded", "false");
    if (document.activeElement?.closest(".menu")) anchor.focus();
  }
  $(".menu")?.remove();
}
window.addEventListener("resize", closeMenus);

/** A small menu under (or above) a button. Items: { label, icon?, checked?, kbd?, small?, disabled?, run, keep? }. */
function menu(anchor, items, { above = false, align = "right" } = {}) {
  const was = anchor.dataset.menuOpen === "1";
  closeMenus();
  if (was) return;
  const el = h(`<div class="menu glass" role="menu"></div>`);
  const fill = () => {
    el.replaceChildren(...items().map((item) => {
      if (item === "-") return h("<hr />");
      if (item.label && item.header) return h(`<div class="label">${esc(item.label)}</div>`);
      const b = h(`<button role="menuitem"${item.disabled ? " disabled" : ""}>
        <span class="check">${item.checked ? icon("check") : ""}</span><span>${esc(item.label)}</span>
        ${item.kbd ? `<kbd>${esc(item.kbd)}</kbd>` : ""}${item.small ? `<small>${esc(item.small)}</small>` : ""}</button>`);
      b.onclick = (e) => {
        e.stopPropagation();
        const index = Array.from(el.children).indexOf(b);
        item.run();
        if (item.keep) {
          fill();
          el.children[index]?.focus();
        } else closeMenus();
      };
      return b;
    }));
  };
  fill();
  viewerEl.append(el);
  anchor.dataset.menuOpen = "1";
  anchor.setAttribute("aria-expanded", "true");
  el.addEventListener("keydown", event => {
    if (!["ArrowUp", "ArrowDown"].includes(event.key)) return;
    event.preventDefault();
    const buttons = Array.from(el.querySelectorAll("button:enabled"));
    const next = buttons.indexOf(document.activeElement) + (event.key === "ArrowUp" ? -1 : 1);
    buttons.at(next % buttons.length)?.focus();
  });
  const a = anchor.getBoundingClientRect(), host = viewerEl.getBoundingClientRect();
  const m = el.getBoundingClientRect();
  let left = align === "right" ? a.right - m.width : a.left;
  left = Math.max(8, Math.min(left, host.width - m.width - 8));
  el.style.left = `${left}px`;
  const top = above ? a.top - m.height - 8 : a.bottom + 8;
  el.style.top = `${Math.max(8, Math.min(top, host.height - m.height - 8))}px`;
  $("button:enabled", el)?.focus({preventScroll:true});
}
document.addEventListener("pointerdown", (e) => {
  if (!e.target.closest(".menu") && !e.target.closest("[data-menu-open]")) {
    closeMenus();
  }
});

function moreMenu(anchor) {
  menu(anchor, () => [
    ...(window.orbitFiles ? [] : [{ label: "Open…", kbd: `${mod}O`, run: pick }, "-"]),
    { label: "Reset View", kbd: "R", run: () => viewer.resetView() },
    { label: "Auto-Rotate", checked: viewer.autoRotate, kbd: "A", run: () => (viewer.autoRotate = !viewer.autoRotate) },
    { label: "Wireframe", disabled: !viewer.originals.size, checked: viewer.wireframe, kbd: "W", run: () => (viewer.wireframe = !viewer.wireframe) },
    ...(viewer.isSkinned ? [{ label: "Show Skeleton", checked: viewer.skeleton, kbd: "K", run: () => (viewer.skeleton = !viewer.skeleton) }] : []),
    "-",
    { label: "Save Snapshot…", kbd: `${mod}S`, run: snapshot },
  ]);
}

function clipMenu(anchor) {
  menu(anchor, () => [
    { label: "Select All", disabled: viewer.queue.length === viewer.clips.length, keep: true, run: () => viewer.selectAll() },
    { label: "Clear All", disabled: viewer.queue.length === 1, keep: true, run: () => viewer.clearAll() },
    "-",
    { label: "Play in turn", header: true },
    ...viewer.clips.map((c) => ({
      label: c.name, small: `${format.seconds(c.duration)} s`, checked: viewer.queue.includes(c.id), keep: true,
      run: () => viewer.toggleClip(c.id),
    })),
  ], { above: true, align: "left" });
  $(".menu")?.classList.add("clips");
}

function speedMenu(anchor) {
  menu(anchor, () => [0.25, 0.5, 1, 1.5, 2].map((s) => ({
    label: format.speed(s), checked: viewer.speed === s,
    run: () => { viewer.speed = s; anchor.textContent = format.speed(s); },
  })), { above: true });
}

async function snapshot() {
  if (!viewer?.model) return;
  const blob = await viewer.snapshot(backdrop());
  await saveImage(blob, `${current?.name || "orbit"}.png`);
}

// MARK: Info and Settings

function rows(pairs) {
  return `<div class="rows">${pairs.filter(Boolean).map(([k, v, code]) =>
    `<div><span>${esc(k)}</span><span>${code ? `<code>${esc(v)}</code>` : esc(v)}</span></div>`).join("")}</div>`;
}

function openInfo() {
  if (!viewer?.stats) return;
  if (sheet.classList.contains("open")) { closeInfo(); return; }
  const s = viewer.stats;
  const { min, max } = viewer.extent;
  const size = { x: max.x - min.x, y: max.y - min.y, z: max.z - min.z };
  const n = (v) => v.toLocaleString(locale);
  sheet.innerHTML = `
    <header><h3>Info</h3><button data-act="close-info">Done</button></header>
    <div class="body">
      <div class="section"><h4>File</h4>${rows([
        ["Name", s.fileName], ["Size", format.bytes(s.fileSize)], ["Format", s.format],
        s.version && ["glTF Version", s.version], s.generator && ["Made With", s.generator], s.copyright && ["Copyright", s.copyright],
      ])}</div>
      <div class="section"><h4>Geometry</h4>${rows([
        ["Triangles", n(s.triangles)], ["Vertices", n(s.vertices)], ["Meshes", n(s.meshes)],
        ["Materials", n(s.materials)], ["Textures", n(s.textures)], ["Dimensions", format.dimensions(size)],
      ])}</div>
      ${viewer.clips.length || s.skins || s.morphTargets ? `<div class="section"><h4>Animation</h4>${rows([
        ...viewer.clips.map((c) => [c.name, `${format.seconds(c.duration)} s`]),
        s.skins && ["Skeletons", n(s.skins)], s.skins && ["Bones", n(s.joints)], s.morphTargets && ["Morph Targets", n(s.morphTargets)],
      ])}</div>` : ""}
      ${s.extensions.length ? `<div class="section"><h4>Extensions</h4>${rows(s.extensions.map((e) => [e, ""]))}</div>` : ""}
    </div>`;
  sheet.inert = false;
  $("[data-act=info]").setAttribute("aria-pressed", "true");
  sheet.classList.add("open");
  viewerEl.classList.add("info-open");
}

function closeInfo() {
  sheet.inert = true;
  $("[data-act=info]").setAttribute("aria-pressed", "false");
  sheet.classList.remove("open");
  viewerEl.classList.remove("info-open");
}

function openSettings() {
  if ($(".scrim")) return;
  const version = "1.1.5";
  const scrim = h(`
    <div class="scrim">
      <div class="dialog" role="dialog" aria-label="Settings">
        <header><h3>Settings</h3><button data-act="done">Done</button></header>
        <div class="body">
          <div class="section"><div class="rows">
            <label>Dark Theme <input type="checkbox" class="switch" ${dark ? "checked" : ""} /></label>
          </div></div>
          <div class="section"><div class="rows">
            <button data-act="clear" class="danger">Clear Recent Models</button>
          </div></div>
          <div class="section"><h4>About</h4><div class="rows">
            <div class="creator">
              <strong>Mert Cobanov</strong>
              <nav aria-label="Contact Mert Cobanov">
                <a href="https://x.com/mertcobanov" title="@mertcobanov" target="_blank" rel="noopener noreferrer">X</a>
                <a href="https://github.com/cobanov" title="@cobanov" target="_blank" rel="noopener noreferrer">GitHub</a>
                <a href="mailto:mertcobanov@gmail.com" title="mertcobanov@gmail.com">Email</a>
              </nav>
            </div>
            <button data-act="privacy">Privacy Policy</button>
            <button data-act="license">License and credits</button>
            <button data-act="support">Support</button>
          </div></div>
          <p class="note">Orbit ${version}. No account, ads or tracking. Models stay on this device.
          Free for noncommercial use. PolyForm Noncommercial 1.0.0 · Open CASCADE (LGPL 2.1).</p>
        </div>
      </div>
    </div>`);
  const close = () => scrim.remove();
  scrim.addEventListener("click", async (e) => {
    if (e.target === scrim) return close();
    const link = e.target.closest(".creator a");
    if (link && (isTauri || window.OrbitAndroid)) {
      e.preventDefault();
      return openLink(link.href);
    }
    const act = e.target.closest("[data-act]")?.dataset.act;
    if (act === "done") close();
    if (act === "license") openLink("https://orbit.cobanov.dev/license");
    if (act === "privacy") openLink("https://orbit.cobanov.dev/privacy");
    if (act === "support") openLink("https://orbit.cobanov.dev/support");
    if (act === "clear" && confirm("Remove every model from Recent? The original files aren't touched.")) {
      await library.clear();
      renderHome();
      close();
    }
  });
  $("input", scrim).addEventListener("change", (e) => {
    dark = e.target.checked;
    settings.write("darkTheme", dark ? "1" : "0");
    applyTheme();
  });
  document.body.append(scrim);
  $("[data-act=done]", scrim).focus();
}

// MARK: Buttons, keys, drops

app.addEventListener("click", (e) => {
  const mode = e.target.closest("[data-mode]")?.dataset.mode;
  if (mode) return viewer.setMode(mode);
  const button = e.target.closest("[data-act]");
  if (!button) return;
  const act = button.dataset.act;
  if (act === "pick") pick();
  if (act === "settings") openSettings();
  if (act === "home") goHome();
  if (act === "info") openInfo();
  if (act === "snapshot") snapshot();
  if (act === "rotate") viewer.autoRotate = !viewer.autoRotate;
  if (act === "fit") viewer.resetView();
  if (act === "angle") menu(button, () => ["Front", "Back", "Right", "Left", "Top", "Bottom"].map(name => ({
    label: name === "Back" ? "Rear" : name, run: () => viewer.setDirection(name),
  })), {align:"left"});
  if (act === "close-info") closeInfo();
  if (act === "more") moreMenu(button);
});

document.addEventListener("keydown", (e) => {
  const cmd = isMac ? e.metaKey : e.ctrlKey;
  if (cmd && e.key.toLowerCase() === "o") { e.preventDefault(); pick(); return; }
  if (cmd && e.key === ",") { e.preventDefault(); openSettings(); return; }
  if (e.key === "Escape") {
    if ($(".scrim")) return $(".scrim").remove();
    if ($(".menu")) return closeMenus();
    if (sheet.classList.contains("open")) return closeInfo();
    return goHome();
  }
  const inViewer = !viewerEl.classList.contains("hidden") && viewer?.model && !$(".scrim");
  if (!inViewer || e.target.matches("input, textarea")) return;
  if (cmd && e.key.toLowerCase() === "s") { e.preventDefault(); snapshot(); return; }
  if (cmd || e.altKey) return;
  const key = e.key.toLowerCase();
  if (key === " " && e.target.closest("button")) return;
  if (key === " " && viewer.clips.length) { e.preventDefault(); viewer.togglePlay(); }
  if (key === "r") viewer.resetView();
  if (key === "a") viewer.autoRotate = !viewer.autoRotate;
  if (key === "w") viewer.wireframe = !viewer.wireframe;
  if (key === "k" && viewer.isSkinned) viewer.skeleton = !viewer.skeleton;
  if (key === "i") openInfo();
});

bindDrop(openFiles, () => toast("The file could not be read."));

// MARK: Start

// Native hosts expose only the selected files through short-lived local URLs.
window.orbitOpen = async entries => {
  const request = ++selection;
  try {
    const files = await Promise.all(entries.map(async ({name,path}) => {
      const res = await fetch(path);
      if (!res.ok) throw Error("The file could not be read.");
      return {name,blob:await res.blob()};
    }));
    if (request !== selection) return;
    if (!window.orbitFiles) return await openFiles(files, request);
    await show(files,{id:null,name:mainFile(files).name});
  } catch {
    if (request !== selection) return;
    if (window.orbitFiles) {
      // Even if fetching the very first file fails, the native host still needs Back.
      viewerEl.classList.remove("hidden");
      status.innerHTML = "<div class='box'><h3>Couldn't Open the Model</h3><p>The file could not be read.</p></div>";
    } else toast("The file could not be read.");
  }
};
window.orbitBack = () => {
  if ($(".scrim")) { $(".scrim").remove(); return true; }
  if (sheet.classList.contains("open")) { closeInfo(); return true; }
  if (!current) return false;
  goHome();
  return true;
};
if (window.orbitFiles) {
  home.classList.add("hidden");
  window.orbitOpen(window.orbitFiles);
} else renderHome();
listenForOpenedFiles(openFiles).catch((error) => toast(error?.message || String(error)));
if (isTauri) import("@tauri-apps/api/window").then(({ getCurrentWindow }) => getCurrentWindow().show()).catch(() => {});

// Checks from the command line: `?open=sample` opens the camera right away.
const params = new URLSearchParams(location.search);
const requested = params.get("open");
if (requested) samples().then(items => {
  const name = requested === "sample" ? "camera" : requested.toLowerCase();
  const item = items.find(item => item.name.toLowerCase() === name);
  if (item) openItem(item);
});

// Only a random local key crosses navigation. A storage-limited browser can pass
// the File objects directly through the same-origin embedding element instead.
const incoming = window.frameElement?.orbitSelection;
if (incoming) {
  delete window.frameElement.orbitSelection;
  openFiles(incoming, ++selection, true);
} else if (location.hash.startsWith("#local=")) {
  const id = location.hash.slice(7);
  history.replaceState(null, "", location.pathname);
  const request = ++selection;
  library.files(id).then(files => {
    if (request !== selection) return;
    const main = files && mainFile(files);
    if (!main) throw Error();
    return show(files, { id, name: main.name.split("/").pop().replace(/\.[^.]+$/, "") });
  }).catch(() => toast("The file could not be read."));
}
