import * as T from 'three'
import {GLTFLoader} from 'three/addons/loaders/GLTFLoader.js'
import {DRACOLoader} from 'three/addons/loaders/DRACOLoader.js'
import {OrbitControls} from 'three/addons/controls/OrbitControls.js'

// Broad reflection cards and narrow strip lights make small bevels readable on bare metal.
function studio(){
  const w=768,h=384,pixels=new Float32Array(w*h*4)
  const lights=[
    [-45,45,82,27,6], [33,68,106,13,6], [88,4,15,95,4], [-107,7,27,92,3],
    [165,24,86,48,7], [-10,-47,120,8,1.7], [23,8,19,73,1.6]
  ]
  for(let y=0;y<h;y++)for(let x=0;x<w;x++){
    const a=x*360/w-180, e=y*180/h-90
    let v=e>0?.18+.09*e/90:.055
    for(const [cx,cy,width,height,gain] of lights){
      const da=Math.abs(a-cx)
      const edge=Math.max(Math.min(da,360-da)*2/width,Math.abs(e-cy)*2/height)
      v+=gain*Math.max(0,Math.min(1,(1-edge)*6))
    }
    const i=(y*w+x)*4
    pixels[i]=v*.97;pixels[i+1]=v;pixels[i+2]=v*1.05;pixels[i+3]=1
  }
  const env=new T.DataTexture(pixels,w,h,T.RGBAFormat,T.FloatType)
  env.mapping=T.EquirectangularReflectionMapping
  env.needsUpdate=true
  return env
}
export async function buildScene(canvas:HTMLCanvasElement,signal:AbortSignal){
  const draco=new DRACOLoader().setDecoderPath('/app/decoders/draco/')
  const file=await new GLTFLoader().setDRACOLoader(draco)
    .loadAsync('/demo/Turbine.glb').finally(()=>draco.dispose())
  signal.throwIfAborted()
  const renderer=new T.WebGLRenderer({canvas,antialias:true,alpha:true,powerPreference:'low-power'})
  renderer.toneMapping=T.ACESFilmicToneMapping
  renderer.toneMappingExposure=1.03
  const scene=new T.Scene()
  scene.environment=studio()
  const view=new T.PerspectiveCamera(28,1,.1,60)
  view.position.set(3.72,2.25,4.06)
  const controls=new OrbitControls(view,canvas)
  controls.enablePan=false
  controls.enableZoom=false
  controls.rotateSpeed=.84
  controls.saveState()
  scene.add(file.scene)
  const key=new T.DirectionalLight(0xf8fcff,2.5)
  key.position.set(1,4,2);scene.add(key)
  const rim=new T.DirectionalLight(0xdce9ff,3)
  rim.position.set(-2,1,-3);scene.add(rim)
  const spin=file.scene.getObjectByName('Rotor')!
  const meshes:T.Mesh[]=[]
  let triangles=0
  file.scene.traverse(m=>{
    if(m instanceof T.Mesh){
      meshes.push(m)
      triangles+=(m.geometry.index?.count??m.geometry.attributes.position.count)/3
    }
  })
  const originals=meshes.map(m=>m.material)
  const clay=new T.MeshStandardMaterial({color:0xa7b2be,metalness:.13,roughness:.52,side:T.DoubleSide})
  const base=new T.MeshBasicMaterial({color:0x101413,polygonOffset:true,polygonOffsetUnits:1,polygonOffsetFactor:1,side:T.DoubleSide})
  const wire=new T.MeshBasicMaterial({color:0xb8ea6b,wireframe:true,transparent:true,opacity:.78})
  const lines=meshes.map(m=>{const l=new T.Mesh(m.geometry,wire); l.visible=false;m.add(l);return l})
  const axes=canvas.parentElement!.parentElement!.querySelectorAll<SVGGElement>('.axes g')
  function orient(){
    const inverse=view.quaternion.clone().invert()
    axes.forEach((el,i)=>{
      const d=new T.Vector3().setComponent(i,1).applyQuaternion(inverse)
      const x=24*d.x, y=-24*d.y
      el.children[0].setAttribute('x2',String(x));el.children[0].setAttribute('y2',String(y))
      el.children[1].setAttribute('x',String(x*1.42));el.children[1].setAttribute('y',String(y*1.42+4))
    })
  }
  function render(){renderer.render(scene,view)}
  function resize(){
    const w=canvas.clientWidth,h=canvas.clientHeight
    if(!w||!h)return
    renderer.setPixelRatio(Math.min(2,Math.max(1.3,devicePixelRatio)))
    renderer.setSize(w,h,false)
    view.aspect=w/h
    view.fov=w<450?25.4:25.1
    view.updateProjectionMatrix()
    render()
  }
  const observer=new ResizeObserver(resize)
  observer.observe(canvas)
  controls.addEventListener('change',()=>{orient();render()});orient()
  let frame=0,active=false,visible=true,last=0
  const tick=(time:number)=>{
    if(!active||!visible)return
    spin.rotation.z+=Math.min(time-last,64)*.00125;last=time
    render()
    frame=requestAnimationFrame(tick)
  }
  const play=(go:boolean)=>{
    cancelAnimationFrame(frame);active=go;last=performance.now()
    if(go&&visible)frame=requestAnimationFrame(tick)
  }
  const watch=new IntersectionObserver(([entry])=>{visible=entry.isIntersecting;play(active)})
  watch.observe(canvas)
  signal.addEventListener('abort',()=>{
    play(false);observer.disconnect();watch.disconnect()
    controls.dispose()
    for(const m of meshes)m.geometry.dispose()
    for(const m of new Set([...originals,wire,base,clay])){m.map?.dispose();m.dispose()}
    scene.environment.dispose();renderer.dispose()
  },{once:true})
  resize()
  return {triangles,play,
    reset(){spin.rotation.z=0;controls.reset();render()},
    turn(dir:number){view.position.applyAxisAngle(view.up,dir*.2);controls.update()},
    mode(name:string){
      meshes.forEach((m,i)=>{m.material=name==='Wireframe'?base:name==='Clay'?clay:originals[i];lines[i].visible=name==='Wireframe'})
      render()
    }
  }
}
