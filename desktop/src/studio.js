import * as THREE from "three";

// The studio a model stands in, the same one the iPhone app builds: a soft sweep, brighter above and darker below,
// with four softboxes (key, fill, rim and a ceiling ring). Made here as an HDR equirect image, then prefiltered.

const boxes = [
  { azimuth: -40, elevation: 38, width: 56, height: 38, intensity: 5.5 }, // key
  { azimuth: 65, elevation: 18, width: 44, height: 30, intensity: 1.6 }, // fill
  { azimuth: 165, elevation: 32, width: 40, height: 46, intensity: 3.2 }, // rim
  { azimuth: 0, elevation: 84, width: 360, height: 14, intensity: 1.4 }, // ceiling
];

function smooth(edge0, edge1, x) {
  const t = Math.min(Math.max((x - edge0) / (edge1 - edge0), 0), 1);
  return t * t * (3 - 2 * t);
}

function radiance(azimuth, elevation) {
  let value = elevation >= 0 ? 0.5 + 0.32 * (elevation / 90) : 0.5 - 0.36 * Math.min(-elevation / 50, 1);
  for (const box of boxes) {
    let da = Math.abs(azimuth - box.azimuth) % 360;
    if (da > 180) da = 360 - da;
    const de = Math.abs(elevation - box.elevation);
    const w = box.width / 2, h = box.height / 2;
    value += smooth(w, w * 0.7, da) * smooth(h, h * 0.7, de) * box.intensity;
  }
  return value;
}

/** A prefiltered environment map for `scene.environment`. */
export function studioEnvironment(renderer) {
  const width = 512, height = 256;
  const data = new Float32Array(width * height * 4);
  for (let y = 0; y < height; y++) {
    // Row 0 of a DataTexture is the bottom of the image.
    const elevation = -90 + ((y + 0.5) / height) * 180;
    for (let x = 0; x < width; x++) {
      // SceneKit's azimuth 0 faces the model's front (+Z); three's equirect centre faces -Z, hence the half turn.
      const azimuth = ((x + 0.5) / width) * 360 - 180 + 180;
      const v = radiance(((azimuth + 180) % 360) - 180, elevation);
      const i = (y * width + x) * 4;
      data[i] = v * 0.995;
      data[i + 1] = v;
      data[i + 2] = v * 1.01;
      data[i + 3] = 1;
    }
  }
  const texture = new THREE.DataTexture(data, width, height, THREE.RGBAFormat, THREE.FloatType);
  texture.mapping = THREE.EquirectangularReflectionMapping;
  texture.colorSpace = THREE.LinearSRGBColorSpace;
  texture.magFilter = THREE.LinearFilter;
  texture.minFilter = THREE.LinearFilter;
  texture.needsUpdate = true;
  const pmrem = new THREE.PMREMGenerator(renderer);
  const target = pmrem.fromEquirectangular(texture);
  texture.dispose();
  pmrem.dispose();
  return target.texture;
}
