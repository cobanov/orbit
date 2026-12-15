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
