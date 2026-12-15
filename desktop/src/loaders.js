import * as THREE from "three";
import { GLTFLoader } from "three/addons/loaders/GLTFLoader.js";
import { DRACOLoader } from "three/addons/loaders/DRACOLoader.js";
import { KTX2Loader } from "three/addons/loaders/KTX2Loader.js";
import { OBJLoader } from "three/addons/loaders/OBJLoader.js";
import { STLLoader } from "three/addons/loaders/STLLoader.js";
import { MeshoptDecoder } from "three/addons/libs/meshopt_decoder.module.js";

export const MODEL_EXTENSIONS = ["glb", "gltf", "obj", "stl"];
export const ACCEPT = ".glb,.gltf,.obj,.stl,.bin,.png,.jpg,.jpeg,.webp,.ktx2";

export const extensionOf = (name) => (name.split(".").pop() || "").toLowerCase();
const baseName = (path) => decodeURIComponent(path.split(/[\\/]/).pop() || path).toLowerCase();

/** A file to read: a name (maybe with folders, as in "scene/textures/a.png") and its bytes. */
export function mainFile(files) {
  return files.find((f) => MODEL_EXTENSIONS.includes(extensionOf(f.name)));
}

let dracoLoader, ktx2Loader;

function decoders(renderer) {
  if (!dracoLoader) {
    dracoLoader = new DRACOLoader().setDecoderPath(new URL("decoders/draco/", document.baseURI).href);
    ktx2Loader = new KTX2Loader().setTranscoderPath(new URL("decoders/basis/", document.baseURI).href).detectSupport(renderer);
  }
  return { dracoLoader, ktx2Loader };
}

export class LoadError extends Error {}

/**
 * Reads a glTF, GLB or STL, with the other files a .gltf points to when they were opened alongside it.
 * Returns { root, clips, stats }.
 */
export async function loadModel(files, renderer, onProgress = () => {}) {
  const main = mainFile(files);
  if (!main) throw new LoadError("orbit opens .glb, .gltf, .obj and .stl files.");
  const ext = extensionOf(main.name);
  const buffer = await main.blob.arrayBuffer();
  onProgress(0.3);
  if (ext === "obj") return loadOBJ(main, buffer);
  if (ext === "stl") return loadSTL(main, buffer);
  return loadGLTF(main, buffer, files, renderer, onProgress);
}

// Geometry only. Ignore material libraries and external paths.
function loadOBJ(main, buffer) {
  const root = new OBJLoader().parse(new TextDecoder().decode(buffer));
  for (const mesh of [...root.children]) {
    if (!mesh.isMesh) {
      root.remove(mesh);
      continue;
    }
    const positions = mesh.geometry.getAttribute("position");
    if (!positions || !positions.array.every(n => Number.isFinite(n) && Math.abs(n) <= 1e9)) {
      throw new LoadError("This OBJ has an invalid vertex or face.");
    }
    mesh.geometry.computeVertexNormals();
    mesh.material = new THREE.MeshStandardMaterial({ color: 0xc7c7c7, roughness: 0.5, side: THREE.DoubleSide });
  }
  const counts = countGeometry(root);
  if (!counts.triangles) throw new LoadError("This OBJ has no polygon faces to show.");
  const stats = {
    fileName: main.name.split(/[\\/]/).pop(), fileSize: main.blob.size, format: "OBJ",
    version: null, generator: null, copyright: null, meshes: root.children.length,
    materials: 0, textures: 0, skins: 0, joints: 0, morphTargets: 0, extensions: [], ...counts,
  };
  return { root, clips: [], stats };
}

async function loadGLTF(main, buffer, files, renderer, onProgress) {
  // A .gltf may point to a .bin and images: serve them from the files opened with it, found by name.
  const byName = new Map();
  const urls = [];
  for (const f of files) {
    if (f === main) continue;
    const url = URL.createObjectURL(f.blob);
    urls.push(url);
    byName.set(f.name.toLowerCase().replace(/\\/g, "/"), url);
    byName.set(baseName(f.name), url);
  }
  const missing = new Set();
  const manager = new THREE.LoadingManager();
  manager.setURLModifier((url) => {
    if (/^(data|blob):/.test(url)) return url;
    const found = byName.get(decodeURIComponent(url).toLowerCase().replace(/^\.\//, "")) ?? byName.get(baseName(url));
    if (!found) {
      missing.add(baseName(url));
      throw new LoadError("Open the model together with its local files.");
    }
    return found;
  });
  const { dracoLoader, ktx2Loader } = decoders(renderer);
  const loader = new GLTFLoader(manager).setDRACOLoader(dracoLoader).setKTX2Loader(ktx2Loader).setMeshoptDecoder(MeshoptDecoder);
  let gltf;
  try {
    gltf = await loader.parseAsync(buffer, "");
  } catch (error) {
    if (missing.size) {
      throw new LoadError(`This .gltf keeps its data in separate files (${[...missing].join(", ")}). ` +
        "Open them together: select them all, or drop the whole folder.");
    }
    throw new LoadError(error?.message || "The file could not be read.");
  } finally {
    setTimeout(() => urls.forEach(URL.revokeObjectURL), 60_000);
  }
  onProgress(0.9);
  const root = gltf.scene || gltf.scenes?.[0];
  if (!root) throw new LoadError("The file has no scene to show.");

  const json = gltf.parser.json;
  const clips = gltf.animations.map((clip, i) => {
    const name = (clip.name || "").trim();
    return { id: i, name: name || `Animation ${i + 1}`, duration: Math.max(clip.duration, 0), clip };
  });
  const joints = new Set((json.skins || []).flatMap((s) => s.joints || []));
  const morphTargets = (json.meshes || []).reduce((n, m) => n + (m.primitives?.[0]?.targets?.length || 0), 0);
  const stats = {
    fileName: main.name.split(/[\\/]/).pop(),
    fileSize: main.blob.size,
    format: extensionOf(main.name) === "glb" ? "glTF Binary" : "glTF",
    version: json.asset?.version,
    generator: json.asset?.generator?.trim() || null,
    copyright: json.asset?.copyright?.trim() || null,
    meshes: (json.meshes || []).length,
    materials: (json.materials || []).length,
    textures: (json.textures || []).length,
    skins: (json.skins || []).length,
    joints: joints.size,
    morphTargets,
    extensions: [...(json.extensionsUsed || [])].sort(),
    ...countGeometry(root),
  };
  return { root, clips, stats };
}

/**
 * STL, the 3D-printing format: a bare list of triangles, binary or text, with no materials, units or "up". By
 * convention it is in millimeters with Z up; orbit turns it into meters with Y up, like glTF, so the dimensions read
 * right and the model stands on the floor. Flat-shaded grey clay, both sides drawn.
 */
function loadSTL(main, buffer) {
  let geometry;
  try {
    geometry = new STLLoader().parse(buffer);
  } catch {
    throw new LoadError("This doesn't look like an STL file.");
  }
  const count = geometry.getAttribute("position")?.count || 0;
  if (count < 3) throw new LoadError("The file has no triangles to show.");
  geometry.rotateX(-Math.PI / 2);
  geometry.scale(0.001, 0.001, 0.001);
  // Exporters often leave the stored normals zero; face normals from the corners are always right.
  geometry.deleteAttribute("normal");
  if (geometry.index) geometry = geometry.toNonIndexed();
  geometry.computeVertexNormals();
  const head = new TextDecoder("ascii").decode(new Uint8Array(buffer, 0, Math.min(5, buffer.byteLength)));
  const binary = !(head.toLowerCase() === "solid" && buffer.byteLength !== 84 + new DataView(buffer).getUint32(80, true) * 50);
  const material = new THREE.MeshStandardMaterial({
    color: geometry.hasAttribute("color") ? 0xffffff : 0xc7c7c7,
    vertexColors: geometry.hasAttribute("color"),
    roughness: 0.5,
    metalness: 0,
    side: THREE.DoubleSide,
  });
  const mesh = new THREE.Mesh(geometry, material);
  mesh.name = main.name.replace(/\.[^.]+$/, "");
  const root = new THREE.Group();
  root.add(mesh);
  const stats = {
    fileName: main.name.split(/[\\/]/).pop(),
    fileSize: main.blob.size,
    format: binary ? "STL Binary" : "STL Text",
    version: null, generator: null, copyright: null,
    meshes: 1, materials: 0, textures: 0, skins: 0, joints: 0, morphTargets: 0, extensions: [],
    triangles: count / 3,
    vertices: count,
  };
  return { root, clips: [], stats };
}

/** What the scene draws: a mesh placed three times counts three times. */
function countGeometry(root) {
  let triangles = 0, vertices = 0;
  root.traverse((o) => {
    if (!o.isMesh || !o.geometry) return;
    const g = o.geometry;
    const v = g.getAttribute("position")?.count || 0;
    vertices += v;
    const elements = g.index ? g.index.count : v;
    triangles += Math.floor(elements / 3);
  });
  return { triangles, vertices };
}
