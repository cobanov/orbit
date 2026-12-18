// Only the network preview needs compression. Keep the original sample
// for the offline apps, native SceneKit reader and download link.
import { NodeIO } from "@gltf-transform/core";
import { ALL_EXTENSIONS } from "@gltf-transform/extensions";
import { draco } from "@gltf-transform/functions";
import codec from "draco3dgltf";

const io = new NodeIO().registerExtensions(ALL_EXTENSIONS).registerDependencies({
  "draco3d.encoder": await codec.createEncoderModule({}),
});
const doc = await io.read("../desktop/public/Turbine.glb");
await doc.transform(draco());
await io.write("../www/demo/Turbine.glb", doc);
