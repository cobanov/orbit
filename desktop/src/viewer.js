import * as THREE from "three";
import { OrbitControls } from "three/addons/controls/OrbitControls.js";
import { studioEnvironment } from "./studio.js";
import { loadModel } from "./loaders.js";

function disposeModel(root) {
  root.traverse((o) => {
    o.geometry?.dispose();
    for (const m of [].concat(o.material || [])) {
      for (const v of Object.values(m)) if (v?.isTexture) v.dispose();
      m.dispose();
    }
  });
}

const FOV = 32;
const ANGLES = {
  Home: [0.62, 0.32],
  Front: [0, 0],
  Right: [Math.PI / 2, 0],
  Back: [Math.PI, 0],
  Left: [-Math.PI / 2, 0],
  Top: [0, Math.PI / 2 - .001],
  Bottom: [0, -Math.PI / 2 + .001],
};

/**
 * The 3D view: one model in orbit's studio, framed so all of it sits in the free part of the window, with its
 * animations driven by orbit's own clock (play, pause, scrub, speed, loop, several clips in turn).
 */
export class Viewer extends EventTarget {
  constructor(canvas) {
    super();
    this.canvas = canvas;
    this.renderer = new THREE.WebGLRenderer({ canvas, antialias: true, alpha: true, preserveDrawingBuffer: false });
    this.renderer.setPixelRatio(Math.min(window.devicePixelRatio, 2));
    this.renderer.outputColorSpace = THREE.SRGBColorSpace;
    this.renderer.toneMapping = THREE.NeutralToneMapping;
    this.renderer.toneMappingExposure = 1;
    this.renderer.shadowMap.enabled = true;
    this.renderer.shadowMap.type = THREE.VSMShadowMap;
    this.renderer.setClearColor(0x000000, 0);

    this.scene = new THREE.Scene();
    this.scene.environment = studioEnvironment(this.renderer);
    this.scene.environmentIntensity = 1.1;
    // Phong materials from MTL and FBX do not get the PBR environment. Also
    // provide a diffuse fill when WebGL cannot filter the floating-point sky.
    this.fill = new THREE.HemisphereLight(0xfffaf5, 0xbac1cf, 0);
    this.scene.add(this.fill);

    this.camera = new THREE.PerspectiveCamera(FOV, 1, 0.01, 1000);
    this.controls = new OrbitControls(this.camera, canvas);
    this.controls.enableDamping = true;
    this.controls.dampingFactor = 0.08;
    this.controls.rotateSpeed = 0.8;
    this.controls.zoomSpeed = 0.9;
    this.controls.screenSpacePanning = true;
    this.controls.autoRotateSpeed = 0.8;
    this.controls.minPolarAngle = .0005;
    this.controls.maxPolarAngle = Math.PI - .0005;
    this.controls.addEventListener("start", () => { this.homing = null; });
    this.originals = new Map();
    this.clay = new THREE.MeshStandardMaterial({color: 0x97a1af, roughness: .68, side: THREE.DoubleSide});
    this.lines = new THREE.MeshBasicMaterial({color: 0xb9e972, wireframe:true, toneMapped:false});
    this.direction = "Home";
    this.mode = "Material";

    // Key light, high and a little to the front left: its soft shadow grounds the model on an invisible floor.
    this.key = new THREE.DirectionalLight(0xffffff, 1.2);
    this.key.castShadow = true;
    this.key.shadow.mapSize.set(1024, 1024);
    this.key.shadow.radius = 10;
    this.key.shadow.blurSamples = 8;
    this.key.shadow.bias = -0.0002;
    this.scene.add(this.key, this.key.target);
    this.floor = new THREE.Mesh(new THREE.PlaneGeometry(1, 1), new THREE.ShadowMaterial({ opacity: 0.3 }));
    this.floor.rotation.x = -Math.PI / 2;
    this.floor.receiveShadow = true;
    this.scene.add(this.floor);

    this.clock = new THREE.Timer();
    this.model = null;
    this.mixer = null;
    this.clips = [];
    this.queue = [];
    this.clipIndex = 0;
    this.time = 0;
    this.playing = false;
    this.speed = 1;
    this.loops = true;
    this.band = { bottom: 0, top: 0 };
    this.homing = null;

    this.resizeObserver = new ResizeObserver(() => this.resize());
    this.resizeObserver.observe(canvas.parentElement);
    this.resize();
    this.renderer.setAnimationLoop(() => this.frame());
  }

  // MARK: Loading

  generation = 0;

  async load(files, onProgress) {
    this.clear();
    const generation = this.generation;
    const { root, clips, stats } = await loadModel(files, this.renderer, onProgress);
    if (generation !== this.generation) {
      disposeModel(root);
      return;
    }
    this.stats = stats;
    this.fill.intensity = ["OBJ","FBX"].includes(stats.format) ? 2.4 : window.orbitFiles ? 1.5 : 0;
    root.traverse((o) => {
      if (o.isMesh) {
        this.originals.set(o, o.material);
        o.castShadow = true;
        o.receiveShadow = false;
        // A skinned mesh's box is its bind pose; the culling box would hide it when it walks away from there.
        if (o.isSkinnedMesh) o.frustumCulled = false;
      }
    });
    this.model = root;
    this.scene.add(root);
    this.clips = clips;
    this.isSkinned = false;
    root.traverse((o) => { if (o.isSkinnedMesh) this.isSkinned = true; });
    if (clips.length) {
      this.mixer = new THREE.AnimationMixer(root);
      this.actions = clips.map((c) => {
        const action = this.mixer.clipAction(c.clip);
        action.setLoop(THREE.LoopOnce);
        action.clampWhenFinished = true;
        return action;
      });
      this.queue = [0];
      this.clipIndex = 0;
      this.time = 0;
      this.applyTime();
      this.playing = true;
    }
    this.frameModel(true);
    this.dispatch("loaded");
    return stats;
  }

  clear() {
    this.generation++;
    this.skeleton = false;
    this.controls.autoRotate = false;
    this.homing = null;
    this.direction = "Home";
    this.setMode("Material");
    this.originals.clear();
    if (this.model) {
      this.scene.remove(this.model);
      disposeModel(this.model);
    }
    this.mixer?.stopAllAction();
    this.model = null;
    this.mixer = null;
    this.clips = [];
    this.actions = [];
    this.queue = [];
    this.playing = false;

    this.floor.visible = true;
    this.stats = null;
  }

  dispose() {
    this.clear();
    this.renderer.setAnimationLoop(null);
    this.resizeObserver.disconnect();
    this.controls.dispose();
    this.clay.dispose();
    this.lines.dispose();
    this.renderer.dispose();
  }

  dispatch(type) { this.dispatchEvent(new Event(type)); }

  // MARK: Framing

  /** Where the model is, as it is drawn now: a skinned mesh's vertices are skinned here, not taken at rest. */
  measure() {
    const box = new THREE.Box3();
    const points = [];
    const v = new THREE.Vector3();
    this.model.updateMatrixWorld(true);
    const meshes = [];
    this.model.traverse((o) => { if ((o.isMesh || o.isPoints || o.isLine) && o.geometry?.getAttribute("position")) meshes.push(o); });
    const total = meshes.reduce((n, m) => n + m.geometry.getAttribute("position").count, 0);
    // Spread over every part by its share of vertices, so a small head on a big body is still measured.
    const budget = 8000;
    for (const mesh of meshes) {
      const position = mesh.geometry.getAttribute("position");
      const share = Math.max(1, Math.round((budget * position.count) / Math.max(total, 1)));
      const step = Math.max(1, Math.floor(position.count / share));
      for (let i = 0; i < position.count; i += step) {
        if (mesh.isSkinnedMesh || mesh.morphTargetInfluences) mesh.getVertexPosition(i, v);
        else v.fromBufferAttribute(position, i);
        v.applyMatrix4(mesh.matrixWorld);
        if (!Number.isFinite(v.x + v.y + v.z)) continue;
        box.expandByPoint(v);
        points.push(v.clone());
      }
    }
    if (box.isEmpty()) box.set(new THREE.Vector3(-0.5, -0.5, -0.5), new THREE.Vector3(0.5, 0.5, 0.5));
    return { box, points };
  }

  /**
   * Points the camera so every measured point lands inside the free band of the view (between the top bar and the
   * animation bar), centred in it, from a three-quarter view a little above. Same method as the iPhone app.
   */
  frameModel(fresh) {
    if (!this.model) return;
    const { box, points } = this.measure();
    this.extent = box;
    const size = box.getSize(new THREE.Vector3());
    const center = box.getCenter(new THREE.Vector3());
    const radius = Math.max(size.length() / 2, 1e-4);

    const [yaw, pitch] = ANGLES[this.direction];
    const back = new THREE.Vector3(Math.cos(pitch)*Math.sin(yaw), Math.sin(pitch), Math.cos(pitch)*Math.cos(yaw));
    const right = new THREE.Vector3(0, 1, 0).cross(back).normalize();
    const up = back.clone().cross(right);
    const height = this.canvas.clientHeight || 1, width = this.canvas.clientWidth || 1;
    const aspect = width / height;
    const half = Math.tan(THREE.MathUtils.degToRad(FOV) / 2);
    const freeTop = 1 - (2 * this.band.top) / height, freeBottom = -1 + (2 * this.band.bottom) / height;
    const bandHalf = Math.max(.23, (freeTop - freeBottom) / 2), lift = (freeTop + freeBottom) / 2;
    const tanY = half * bandHalf * 0.9, tanX = half * aspect * 0.9;
    const sample = points.length ? points : [box.min, box.max];

    let target = center.clone();
    let distance = radius * 3;
    const fit = () => {
      let d = 0;
      for (const p of sample) {
        const q = p.clone().sub(target);
        const c = q.dot(back);
        d = Math.max(d, c + Math.abs(q.dot(right)) / tanX, c + Math.abs(q.dot(up)) / tanY);
      }
      return Math.max(d, radius * 0.5);
    };
    for (let pass = 0; pass < 3; pass++) {
      distance = fit();
      let xl = Infinity, xh = -Infinity, yl = Infinity, yh = -Infinity;
      for (const p of sample) {
        const q = p.clone().sub(target);
        const depth = distance - q.dot(back);
        const x = q.dot(right) / depth, y = q.dot(up) / depth;
        xl = Math.min(xl, x); xh = Math.max(xh, x); yl = Math.min(yl, y); yh = Math.max(yh, y);
      }
      target.addScaledVector(right, ((xl + xh) / 2) * distance).addScaledVector(up, ((yl + yh) / 2 - lift * half) * distance);
    }
    distance = fit();

    this.home = { target: target.clone(), position: target.clone().addScaledVector(back, distance) };
    this.camera.near = Math.max(distance / 500, radius / 1000);
    this.camera.far = distance * 50 + radius * 10;
    this.camera.updateProjectionMatrix();
    this.controls.minDistance = radius * 0.05;
    this.controls.maxDistance = distance * 12;
    if (fresh) {
      this.camera.position.copy(this.home.position);
      this.controls.target.copy(this.home.target);
      this.controls.update();
    }

    // Light, shadow and floor sized to the model, so a ring and a building look alike.
    const dir = new THREE.Vector3(-0.12, 1, 0.16).normalize();
    this.key.position.copy(center).addScaledVector(dir, radius * 6);
    this.key.target.position.copy(center);
    const s = this.key.shadow.camera;
    s.left = s.bottom = -radius * 1.6;
    s.right = s.top = radius * 1.6;
    s.near = radius * 0.05;
    s.far = radius * 14;
    s.updateProjectionMatrix();
    this.key.shadow.bias = -0.0005;
    this.key.shadow.normalBias = radius * 0.002;
    this.floor.scale.setScalar(radius * 40);
    this.floor.position.set(center.x, box.min.y, center.z);
  }

  setBand(top, bottom) {
    const changed = top !== this.band.top || bottom !== this.band.bottom;
    this.band = { top, bottom };
    if (changed && this.model) this.reframe();
  }

  setDirection(name) {
    if (!this.model || !Object.hasOwn(ANGLES, name)) return;
    this.controls.autoRotate = false;
    this.homing = null;
    this.direction = name;
    // Flush residual orbit damping before snapping to a measured projection.
    this.controls.enableDamping = false;
    this.controls.update();
    this.controls.enableDamping = true;
    this.frameModel(true);
    this.dispatch("options");
  }

  resetView() {
    if (!this.model) return;
    this.direction = "Home";
    this.controls.autoRotate = false;
    this.frameModel(false);
    this.dispatch("options");
    this.homing = { from: this.camera.position.clone(), fromTarget: this.controls.target.clone(), t: 0 };
  }

  // Preserve the user's orientation, relative zoom and pan when the usable area changes.
  reframe() {
    const previous = this.home;
    if (!previous) return this.frameModel(true);
    this.frameModel(false);
    const ratio = this.home.position.distanceTo(this.home.target) / previous.position.distanceTo(previous.target);
    for (const point of [this.controls.target, this.camera.position]) {
      point.sub(previous.target).multiplyScalar(ratio).add(this.home.target);
    }
    this.camera.lookAt(this.controls.target);
  }

  resize() {
    const parent = this.canvas.parentElement;
    const w = parent.clientWidth, h = parent.clientHeight;
    if (!w || !h) return;
    this.renderer.setSize(w, h, false);
    this.camera.aspect = w / h;
    this.camera.updateProjectionMatrix();
    if (this.model) this.reframe();
  }

  // MARK: Options

  get autoRotate() { return this.controls.autoRotate; }
  set autoRotate(on) { this.controls.autoRotate = on; this.dispatch("options"); }

  get wireframe() { return this.mode === "Wireframe"; }
  set wireframe(on) { this.setMode(on ? "Wireframe" : "Material"); }

  setMode(mode) {
    if (!["Material", "Clay", "Wireframe"].includes(mode)) return;
    if (mode !== "Material" && !this.originals.size) return;
    this.mode = mode;
    // Swap only the binding. Keep imported arrays, textures, rig and morph targets intact.
    for (const [mesh, original] of this.originals) {
      mesh.material = mode === "Material" ? original : mode === "Clay" ? this.clay : this.lines;
    }
    this.floor.visible = !this.wireframe;
    this.dispatch("options");
  }

  get skeleton() { return !!this.skeletonHelper; }
  set skeleton(on) {
    if (on && !this.skeletonHelper && this.model) {
      this.skeletonHelper = new THREE.SkeletonHelper(this.model);
      this.skeletonHelper.material.depthTest = false;
      this.skeletonHelper.material.linewidth = 2;
      this.skeletonHelper.renderOrder = 10;
      this.scene.add(this.skeletonHelper);
    } else if (!on && this.skeletonHelper) {
      this.scene.remove(this.skeletonHelper);
      this.skeletonHelper.dispose?.();
      this.skeletonHelper = null;
    }
  }

  /** A PNG of the view as it is, on the backdrop's colours. */
  async snapshot(backdrop) {
    this.renderer.render(this.scene, this.camera);
    const src = this.canvas;
    const out = document.createElement("canvas");
    out.width = src.width;
    out.height = src.height;
    const ctx = out.getContext("2d");
    const g = ctx.createLinearGradient(0, 0, 0, out.height);
    g.addColorStop(0, backdrop[0]);
    g.addColorStop(1, backdrop[1]);
    ctx.fillStyle = g;
    ctx.fillRect(0, 0, out.width, out.height);
    ctx.drawImage(src, 0, 0);
    return new Promise((resolve) => out.toBlob(resolve, "image/png"));
  }

  /** A small square picture for the recent list. */
  thumbnail(backdrop, size = 320) {
    this.renderer.render(this.scene, this.camera);
    const src = this.canvas;
    const out = document.createElement("canvas");
    out.width = size;
    out.height = Math.round(size * 0.75);
    const ctx = out.getContext("2d");
    const g = ctx.createLinearGradient(0, 0, 0, out.height);
    g.addColorStop(0, backdrop[0]);
    g.addColorStop(1, backdrop[1]);
    ctx.fillStyle = g;
    ctx.fillRect(0, 0, out.width, out.height);
    const scale = Math.max(out.width / src.width, out.height / src.height);
    const w = src.width * scale, h = src.height * scale;
    ctx.drawImage(src, (out.width - w) / 2, (out.height - h) / 2, w, h);
    return out.toDataURL("image/jpeg", 0.85);
  }

  // MARK: Animation

  get clip() { return this.clips[this.clipIndex]; }
  /** The chosen clips, in file order, play one after another. */
  get runDuration() { return this.queue.reduce((t, i) => t + this.clips[i].duration, 0); }
  get runTime() {
    let t = 0;
    for (const i of this.queue) { if (i === this.clipIndex) break; t += this.clips[i].duration; }
    return t + this.time;
  }

  applyTime() {
    if (!this.mixer) return;
    this.actions.forEach((a, i) => {
      if (i === this.clipIndex) {
        a.enabled = true;
        a.setEffectiveWeight(1);
        if (!a.isRunning()) a.play();
        a.paused = true;
        a.time = Math.min(this.time, this.clip.duration);
      } else if (a.isRunning() || a.enabled) {
        a.stop();
      }
    });
    this.mixer.update(0);
  }

  /** Jumps to a time across the whole run of chosen clips. */
  seekRun(t) {
    let rest = Math.max(0, Math.min(t, this.runDuration));
    for (const i of this.queue) {
      const d = this.clips[i].duration;
      if (rest <= d || i === this.queue[this.queue.length - 1]) {
        if (i !== this.clipIndex) this.dispatch("clipchange");
        this.clipIndex = i;
        this.time = Math.min(rest, d);
        break;
      }
      rest -= d;
    }
    this.applyTime();
    this.dispatch("time");
  }

  toggleClip(id) {
    const chosen = new Set(this.queue);
    if (chosen.has(id)) {
      if (chosen.size === 1) return; // one clip always stays
      chosen.delete(id);
    } else chosen.add(id);
    this.setQueue([...chosen]);
  }

  selectAll() { this.setQueue(this.clips.map((c) => c.id)); }
  clearAll() { this.setQueue([this.clipIndex]); }

  setQueue(ids) {
    this.queue = [...ids].sort((a, b) => a - b);
    if (!this.queue.includes(this.clipIndex)) {
      // The one playing was taken out: go on with the next chosen one.
      this.clipIndex = this.queue.find((i) => i > this.clipIndex) ?? this.queue[0];
      this.time = 0;
      this.applyTime();
      this.dispatch("clipchange");
    }
    this.dispatch("queue");
  }

  play() {
    if (!this.mixer) return;
    if (!this.loops && this.clipIndex === this.queue[this.queue.length - 1] && this.time >= this.clip.duration - 1e-4) {
      this.clipIndex = this.queue[0];
      this.time = 0;
      this.dispatch("clipchange");
    }
    this.playing = true;
    this.dispatch("playing");
  }
  pause() { this.playing = false; this.dispatch("playing"); }
  togglePlay() { this.playing ? this.pause() : this.play(); }

  advance(dt) {
    if (!this.mixer || !this.playing) return;
    this.time += dt * this.speed;
    const duration = this.clip.duration;
    if (this.time >= duration) {
      const at = this.queue.indexOf(this.clipIndex);
      const last = at === this.queue.length - 1;
      if (last && !this.loops) {
        this.time = duration;
        this.playing = false;
        this.dispatch("playing");
      } else {
        const next = this.queue[last ? 0 : at + 1];
        this.time = duration > 0 ? (this.time - duration) % Math.max(this.clips[next].duration, 1e-3) : 0;
        if (next !== this.clipIndex) {
          this.clipIndex = next;
          this.dispatch("clipchange");
        }
      }
    }
    this.applyTime();
    this.dispatch("time");
  }

  // MARK: Loop

  frame() {
    if (!this.model) return;
    this.clock.update();
    const dt = Math.min(this.clock.getDelta(), 0.1);
    this.advance(dt);
    if (this.homing) {
      const h = this.homing;
      h.t = Math.min(h.t + dt / 0.45, 1);
      const e = 1 - Math.pow(1 - h.t, 3);
      this.camera.position.lerpVectors(h.from, this.home.position, e);
      this.controls.target.lerpVectors(h.fromTarget, this.home.target, e);
      if (h.t >= 1) this.homing = null;
    }
    this.controls.update(dt);
    this.renderer.render(this.scene, this.camera);
  }
}
