// Copies what the viewer loads at run time into public/: three's Draco and Basis decoders and the sample robot.
import { cpSync, mkdirSync } from "node:fs";
const libs = "node_modules/three/examples/jsm/libs";
mkdirSync("public/decoders/draco", { recursive: true });
mkdirSync("public/decoders/basis", { recursive: true });
for (const f of ["draco_decoder.js", "draco_decoder.wasm", "draco_wasm_wrapper.js"]) cpSync(`${libs}/draco/gltf/${f}`, `public/decoders/draco/${f}`);
for (const f of ["basis_transcoder.js", "basis_transcoder.wasm"]) cpSync(`${libs}/basis/${f}`, `public/decoders/basis/${f}`);
cpSync("../App/Samples/Robot.glb", "public/Robot.glb");
cpSync("../www/img/icon-256.png", "public/icon.png");
