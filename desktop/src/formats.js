import * as THREE from "three";
import { unzipSync } from "fflate";
import { MTLLoader } from "three/addons/loaders/MTLLoader.js";
import { OBJLoader } from "three/addons/loaders/OBJLoader.js";
import { DRACOLoader } from "three/addons/loaders/DRACOLoader.js";
import { PLYLoader } from "three/addons/loaders/PLYLoader.js";
import { ThreeMFLoader } from "three/addons/loaders/3MFLoader.js";
import { FBXLoader } from "three/addons/loaders/FBXLoader.js";
import { USDLoader } from "three/addons/loaders/USDLoader.js";

const text = data => new TextDecoder().decode(data);
const ext = path => path.split(".").pop().toLowerCase();
const nameOf = path => path.replaceAll("\\","/").split("/").pop();
const dir = path => path.slice(0, path.length - nameOf(path).length);

function clean(path) {
  try { path = decodeURIComponent(path); } catch { /* literal percent sign */ }
  const parts = [];
  for (const item of path.replaceAll("\\","/").split("/")) {
    if (item === "..") parts.pop();
    else if (item && item !== ".") parts.push(item);
  }
  return parts.join("/").toLowerCase();
}

// Resolve only within a selection. A basename is usable only when unambiguous.
export function localFile(files, path) {
  const key = clean(path);
  const exact = files.find(f => clean(f.name) === key);
  if (exact) return exact;
  const matches = files.filter(f => nameOf(clean(f.name)) === nameOf(key));
  return matches.length === 1 ? matches[0] : undefined;
}

// Read in memory. No paths from an archive are written to the device.
export function unpack(buffer, metadataOnly = false) {
  let count = 0, total = 0;
  const seen = new Set();
  const zip = unzipSync(new Uint8Array(buffer), {filter(entry) {
    total += entry.originalSize;
    if (++count > 2048 || total > 256 * 1024 * 1024 || entry.originalSize > 160 * 1024 * 1024) {
      throw Error("Archive too large. Use fewer files or a smaller model.");
    }
    const path = entry.name.replaceAll("\\","/");
    if (/^(\/|[a-z]:)/i.test(path) || path.includes("\0") || path.split("/").includes("..")) throw Error("Unsafe archive path.");
    if (path.endsWith("/") || path.startsWith("__MACOSX/") || nameOf(path).startsWith(".")) return false;
    if (seen.has(clean(path))) throw Error("Duplicate archive entry.");
    seen.add(clean(path));
    return !metadataOnly || /^3d\/[^/]+\.model$/i.test(path);
  }});
  return Object.entries(zip).map(([name, bytes]) => ({name, blob:new Blob([bytes])}));
}

function resources(files) {
  const manager = new THREE.LoadingManager(), urls = new Map();
  manager.setURLModifier(url => {
    if (/^(blob:|data:image\/)/i.test(url)) return url;
    const file = localFile(files, url);
    if (!file) throw Error("Missing texture: " + nameOf(url));
    if (!urls.has(file)) urls.set(file, URL.createObjectURL(file.blob));
    return urls.get(file);
  });
  return {manager, release: () => { for (const url of urls.values()) URL.revokeObjectURL(url); }};
}

async function obj(main, buffer, files, manager) {
  const data = text(buffer);
  const loader = new OBJLoader(manager);
  const libraries = [...data.matchAll(/^\s*mtllib[ \t]+(.+)$/gmi)]
    .map(match => localFile(files, dir(main.name) + match[1].trim())).filter(Boolean);
  if (!libraries.length && files.filter(f => ext(f.name) === "mtl").length === 1)
    libraries.push(files.find(f => ext(f.name) === "mtl"));
  const creators = [];
  for (const file of new Set(libraries)) {
    const raw = await file.blob.text();
    const material = new MTLLoader(manager).parse(raw, dir(file.name));
    creators.push(material);
  }
  if (creators.length) loader.setMaterials({create(name) {
    return creators.find(m => Object.hasOwn(m.materialsInfo, name))?.create(name);
  }});
  const root = loader.parse(data);
  for (const mesh of [...root.children]) {
    if (!mesh.isMesh) { root.remove(mesh); continue; }
    if (!creators.length) mesh.material = new THREE.MeshStandardMaterial({color:0xc7c7c7,roughness:0.5});
    for (const mat of [].concat(mesh.material)) mat.side = THREE.DoubleSide;
  }
  return root;
}

let cad;
async function loadCAD(buffer, format) {
  cad ??= new Promise((resolve,reject) => {
    const script = document.createElement("script");
    script.src = new URL("cad/occt-import-js.js", document.baseURI).href;
    script.onerror = () => reject(Error("CAD reader unavailable."));
    script.onload = () => resolve(globalThis.occtimportjs({
      locateFile: name => new URL("cad/" + name, document.baseURI).href,
    }));
    document.head.append(script);
  });
  const occt = await cad;
  const method = format === "STEP" ? "ReadStepFile" : "ReadIgesFile";
  const model = occt[method](new Uint8Array(buffer), {linearUnit:"millimeter"});
  if (!model.success) throw Error("Cannot read this CAD model.");
  const root = new THREE.Group();
  for (const part of model.meshes) {
    const g = new THREE.BufferGeometry();
    g.setAttribute("position", new THREE.Float32BufferAttribute(part.attributes.position.array,3));
    g.setIndex(Array.from(part.index.array));
    if (part.attributes.normal) g.setAttribute("normal",new THREE.Float32BufferAttribute(part.attributes.normal.array,3));
    else g.computeVertexNormals();
    const color = part.color ? new THREE.Color().fromArray(part.color) : new THREE.Color(0xc7c7c7);
    // Some exporters use pure black for an unpainted solid. Keep its edges readable.
    if (color.r + color.g + color.b < .001) color.setHex(0x848a93);
    const mesh = new THREE.Mesh(g,new THREE.MeshStandardMaterial({color,side:THREE.DoubleSide}));
    mesh.name = part.name || "";
    root.add(mesh);
  }
  root.scale.setScalar(.001);
  root.rotation.x = -Math.PI/2;
  return root;
}

// Standalone Draco can include point clouds. Use Three's full, locally bundled
// decoder here, keeping the smaller glTF-specific decoder for GLB and glTF.
let standaloneDraco;
async function decodeDraco(buffer) {
  if (buffer.byteLength < 11 || text(buffer.slice(0,5)) !== "DRACO") {
    throw Error("This file does not contain Draco geometry.");
  }
  standaloneDraco ??= new DRACOLoader();
  // Read raw values before sRGB conversion. Scanners export both 8-bit
  // colors and floating-point colors in the range 0–1.
  const geometry = await new Promise((resolve,reject) => {
    standaloneDraco.decodeDracoFile(buffer, resolve, null, null, THREE.LinearSRGBColorSpace, reject);
  });
  const colors = geometry.getAttribute("color");
  if (colors) {
    const scale = colors.array.some(v => v > 1) ? 1/255 : 1;
    const c = new THREE.Color();
    for (let i = 0; i < colors.count; i++) {
      c.fromBufferAttribute(colors,i).multiplyScalar(scale).convertSRGBToLinear();
      colors.setXYZ(i,c.r,c.g,c.b);
      if (colors.itemSize === 4) colors.setW(i,colors.getW(i)*scale);
    }
  }
  return geometry;
}

async function parse(main, buffer, files, manager, format) {
  if (format === "OBJ") return obj(main,buffer,files,manager);
  if (format === "PLY" || format === "DRC") {
    const geometry = format === "DRC" ? await decodeDraco(buffer) : new PLYLoader(manager).parse(buffer);
    const position = geometry.getAttribute("position");
    if (!position?.count || position.itemSize !== 3) throw Error("Missing 3D positions.");
    const vertexColors = !!geometry.getAttribute("color");
    if (!geometry.index) {
      geometry.computeBoundingSphere();
      return new THREE.Points(geometry,new THREE.PointsMaterial({
        size:Math.max(geometry.boundingSphere.radius * .007,.000001),vertexColors,
        color:vertexColors ? 0xffffff : 0x555555,
      }));
    }
    if (!geometry.getAttribute("normal")) geometry.computeVertexNormals();
    return new THREE.Mesh(geometry,new THREE.MeshStandardMaterial({vertexColors,side:THREE.DoubleSide}));
  }
  if (format === "3MF") {
    const [model] = unpack(buffer,true);
    const source = model ? await model.blob.slice(0,8192).text() : "";
    const unit = /<model\b[^>]*\bunit\s*=\s*["'](\w+)/i.exec(source)?.[1]?.toLowerCase() || "millimeter";
    const root = new ThreeMFLoader(manager).parse(buffer);
    root.scale.setScalar(({micron:.000001,millimeter:.001,centimeter:.01,inch:.0254,foot:.3048,meter:1})[unit] ?? .001);
    root.rotation.x = -Math.PI/2;
    return root;
  }
  if (format === "USDZ") {
    unpack(buffer,true);
    return new Promise((resolve,reject) => new USDLoader(manager).parse(buffer,"",resolve,reject));
  }
  if (format === "FBX") {
    const root = new FBXLoader(manager).parse(buffer,dir(main.name));
    const wrapper = new THREE.Group();
    wrapper.scale.setScalar(.01);
    wrapper.add(root);
    wrapper.animations = root.animations;
    return wrapper;
  }
  return loadCAD(buffer,format);
}

export async function extendedModel(main,buffer,files) {
  const suffix = ext(main.name).toUpperCase();
  const format = ({STP:"STEP",IGS:"IGES"})[suffix] || suffix;
  const {manager,release} = resources(files);
  let pending = 0, done, failed = false;
  manager.onStart = () => { pending = 1; };
  manager.onError = () => { failed = true; };
  manager.onLoad = () => { pending = 0; done?.(); };
  try {
    const root = await parse(main,buffer,files,manager,format);
    if (pending) await new Promise(resolve => { done = resolve; });
    if (failed) throw Error("A texture could not be read.");
    const materials = new Set(), textures = new Set(), bones = new Set();
    let vertices = 0, triangles = 0, meshes = 0, skins = 0, morphTargets = 0;
    root.traverse(o => {
      if (o.isBone) bones.add(o);
      if (!o.isMesh && !o.isPoints) return;
      const g = o.geometry, pos = g.getAttribute("position");
      if (!pos || !pos.array.every(n => Number.isFinite(n) && Math.abs(n)<=1e9)) throw Error("Invalid model coordinates.");
      vertices += pos.count;
      if (o.isMesh) triangles += Math.floor((g.index?.count ?? pos.count)/3);
      if (o.isSkinnedMesh) skins++;
      morphTargets += o.morphTargetInfluences?.length || 0;
      meshes++;
      for (const m of [].concat(o.material)) {
        materials.add(m);
        for (const value of Object.values(m)) if (value?.isTexture) textures.add(value);
      }
    });
    if (!vertices || (!triangles && !root.isPoints)) throw Error("No geometry to display.");
    const clips = root.animations.map((clip,id)=>({id,name:clip.name || "Animation "+(id+1),duration:clip.duration,clip}));
    return {root,clips,stats:{format,fileName:nameOf(main.name),fileSize:main.blob.size,
      meshes,vertices,triangles,materials:materials.size,textures:textures.size,
      skins,joints:bones.size,morphTargets,extensions:[]}};
  } finally { release(); }
}
