import test from "node:test";
import assert from "node:assert/strict";
import { loadModel, LoadError } from "./src/loaders.js";

const open = (name, data) => loadModel([{ name, blob: new Blob([data]) }]);
const verts = "v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\n";

test("OBJ faces with negative indices, ignores material libraries", async () => {
  const model = await open("mesh.OBJ", "mtllib missing.mtl\n" + verts + "f -4 -3 -2 -1");
  assert.equal(model.stats.format, "OBJ");
  assert.equal(model.stats.triangles, 2);
  assert.equal(model.root.children[0].material.map, null);
});

test("invalid OBJ geometry", async () => {
  for (const face of ["", "f 1 2 6", "f 1 2 0"]) await assert.rejects(open("mesh.obj", verts + face), LoadError);
});

test("text and binary STL", async () => {
  const text = "solid x\nfacet normal 0 0 1\nouter loop\nvertex 0 0 0\nvertex 1 0 0\nvertex 0 1 0\nendloop\nendfacet\nendsolid x";
  const binary = new DataView(new ArrayBuffer(134));
  binary.setUint32(80, 1, true);
  binary.setFloat32(108, 1, true);
  binary.setFloat32(124, 1, true);
  for (const file of [text, binary.buffer]) assert.equal((await open("shape.stl", file)).stats.triangles, 1);
});

import { ACCEPT, mainFile } from "./src/files.js";

test("DRC is selectable and invalid Draco files fail before decoding", async () => {
  assert.ok(ACCEPT.split(",").includes(".drc"));
  assert.equal(mainFile([{name:"side.bin"},{name:"scan.DRC"}]).name,"scan.DRC");
  assert.deepEqual(modelSelection([{name:"scan.DRC"},{name:"side.bin"}]),[{name:"scan.DRC"}]);
  await assert.rejects(open("scan.drc","bad"), /Draco geometry/);
  await assert.rejects(open("scan.zip",zipSync({"data/mesh.DRC":strToU8("DRACO")})), /Draco geometry/);
});

import { zipSync, strToU8 } from "fflate";
import { localFile, unpack } from "./src/formats.js";

test("OBJ resolves material library relative to the model inside ZIP", async () => {
  const zip = zipSync({
    "models/chair.obj": strToU8("mtllib ../paint/red.mtl\n" + verts + "usemtl paint\nf 1 2 3"),
    "paint/red.mtl": strToU8("newmtl paint\nKd 1 0 0"),
    "other/red.mtl": strToU8("newmtl paint\nKd 0 0 1"),
  });
  const model = await open("chair.zip",zip);
  assert.equal(model.stats.triangles,1);
  assert.equal(model.root.children[0].material.color.getHex(),0xff0000);
});

test("untrusted ZIP paths, nested archives and duplicates are rejected", async () => {
  const body = strToU8(verts + "f 1 2 3");
  for (const name of ["../x.obj", "/x.obj", "C:\\models\\x.obj"]) {
    assert.throws(()=>unpack(zipSync({[name]:body})),/Unsafe/);
  }
  assert.throws(()=>unpack(zipSync({"chair.obj":body, "Chair.OBJ":body})),/Duplicate/);
  await assert.rejects(open("nested.zip", zipSync({"inner.zip":zipSync({"x.obj":body})})),LoadError);
});

test("ambiguous texture basenames never pick a random file", () => {
  const files = [{name:"one/body.png"},{name:"two/body.png"}];
  assert.equal(localFile(files,"BODY.png"),undefined);
  assert.equal(localFile(files,"two\\body.png"),files[1]);
});

test("PLY point clouds and indexed meshes", async () => {
  const header = "ply\nformat ascii 1.0\nelement vertex 3\nproperty float x\nproperty float y\nproperty float z\n";
  const body = "end_header\n0 0 0\n1 0 0\n0 1 0\n";
  const cloud = await open("scan.ply", header + body);
  assert.equal(cloud.root.isPoints,true);
  assert.equal(cloud.stats.vertices,3);
  const mesh = await open("mesh.ply", header+"element face 1\nproperty list uchar int vertex_indices\n"+body+"3 0 1 2\n");
  assert.equal(mesh.stats.triangles,1);
});

import { modelSelection } from "./src/files.js";
import { add, MAX_BYTES } from "./src/library.js";

test("a folder keeps one model and companions without unrelated documents", () => {
  const files = ["notes.pdf", "a/chair.obj", "b/table.obj", "a/paint.MTL", "a/wood.png"]
    .map(name => ({name}));
  assert.deepEqual(modelSelection(files), [files[1],files[3],files[4]]);
  assert.deepEqual(modelSelection([{name:"part.stl"}, ...files]), [{name:"part.stl"}]);
});

test("an oversized model never reaches IndexedDB or evicts an older entry", async () => {
  const main = {name:"big.obj",blob:{size:MAX_BYTES}};
  assert.equal(await add("big", main, [main,{name:"wood.png",blob:{size:1}}]),null);
});
