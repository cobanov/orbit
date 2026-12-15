// Copies what the viewer loads at run time into public/: three's Draco and Basis decoders and the sample camera.
import { cpSync, mkdirSync } from "node:fs";
const libs = "node_modules/three/examples/jsm/libs";
mkdirSync("public/decoders/draco", { recursive: true });
mkdirSync("public/decoders/basis", { recursive: true });
for (const f of ["draco_decoder.js", "draco_decoder.wasm", "draco_wasm_wrapper.js"]) cpSync(`${libs}/draco/gltf/${f}`, `public/decoders/draco/${f}`);
for (const f of ["basis_transcoder.js", "basis_transcoder.wasm"]) cpSync(`${libs}/basis/${f}`, `public/decoders/basis/${f}`);
cpSync("../App/Samples/Camera.glb", "public/Camera.glb");
cpSync("../www/img/icon-256.png", "public/icon.png");

// Keep OCCT and its license files separate and replaceable. Only CAD imports load it.
mkdirSync("public/cad", {recursive:true});
for (const file of ["occt-import-js.js", "occt-import-js.wasm", "license.occt.txt", "license.occt-import-js.txt"]) {
  cpSync("node_modules/occt-import-js/dist/" + file, "public/cad/" + file);
}

cpSync("../LICENSE", "public/license.txt");
cpSync("../THIRD_PARTY_NOTICES.txt", "public/notices.txt");

cpSync("../www/img/orbit.svg", "public/mark.svg");
cpSync("../www/fonts", "public/fonts", {recursive:true});
