// Original gallery models. Coordinates in metres unless the target format uses millimetres.
import * as T from 'three'
import {RoundedBoxGeometry} from 'three/addons/geometries/RoundedBoxGeometry.js'
import {GLTFExporter} from 'three/addons/exporters/GLTFExporter.js'
import {USDZExporter} from 'three/addons/exporters/USDZExporter.js'
import {OBJExporter} from 'three/addons/exporters/OBJExporter.js'
import {STLExporter} from 'three/addons/exporters/STLExporter.js'
import {zipSync, strToU8} from 'fflate'

const tau = Math.PI * 2, {sin, cos} = Math
const archive = entries => zipSync(entries, {mtime: new Date(2020,0,1)})
const finish = (color,metalness=.1,roughness=.34) => new T.MeshStandardMaterial({color,metalness,roughness})
const silver = finish(0xd7deec,.8), gold = finish(0xf2bb63,.78), ink = finish(0x263042,.48)
function add(parent, object, x=0,y=0,z=0) {
  object.position.set(x,y,z)
  parent.add(object)
  return object
}
function part(parent, shape, mat, ...xyz) {
  return add(parent,new T.Mesh(shape,mat),...xyz)
}
function box(parent,mat,w,h,d,x,y,z,r=0) {
  return part(parent,r ? new RoundedBoxGeometry(w,h,d,2,r) : new T.BoxGeometry(w,h,d),mat,x,y,z)
}
function drum(parent,mat,r,h,x,y,z,segments=32) {
  return part(parent,new T.CylinderGeometry(r,r,h,segments),mat,x,y,z)
}
function rod(parent,mat,r,a,b) {
  const start = new T.Vector3(...a), end = new T.Vector3(...b)
  const center = start.clone().lerp(end,.5)
  const body = drum(parent,mat,r,start.distanceTo(end),...center.toArray(),12)
  body.quaternion.setFromUnitVectors(new T.Vector3(0,1,0),end.sub(start).normalize())
}
function surface(w,h,draw) {
  const canvas = document.createElement('canvas')
  canvas.width=w
  canvas.height=h
  draw(canvas.getContext('2d'))
  const texture = new T.CanvasTexture(canvas)
  texture.colorSpace = T.SRGBColorSpace
  return texture
}
async function satellite() {
  const root = new T.Group()
  const panels = finish(0xffffff,.36,.25)
  panels.map = surface(512,768,ctx=>{
    ctx.fillStyle='#b1bbd3'
    ctx.fillRect(0,0,512,768)
    for(let y=0;y<12;y++) for(let x=0;x<8;x++){
      ctx.fillStyle=['#284cbb','#3455cf','#263ea2'][(y*7+x*x)%3]
      ctx.beginPath()
      ctx.roundRect(x*64+1,y*64+1,62,62,7)
      ctx.fill()
      ctx.fillStyle='#789af9'
      for(let j=1;j<8;j++) ctx.fillRect(x*64+8*j,y*64+3,1,58)
      ctx.fillStyle='#afb5cf'
      ctx.fillRect(x*64+2,y*64+32,60,2)
    }
  })
  const foil = finish(0xffbc42,.63,.47)
  const body = new T.BoxGeometry(.82,.94,.72,24,24,24)
  const p = body.attributes.position
  for(let i=0;i<p.count;i++){
    const v = new T.Vector3().fromBufferAttribute(p,i)
    v.multiplyScalar(1+.035*sin(v.x*105+v.y*37)*cos(v.z*64-v.x*22+v.y*123))
    p.setXYZ(i,v.x,v.y,v.z)
  }
  body.computeVertexNormals()
  part(root,body,foil)
  for(const side of [-1,1]){
    box(root,silver,.91,.045,.8,0,side*.485,0)
    box(root,ink,.76,.065,.71,0,side*.535,0)
    for(const z of [-.37,.37]) box(root,silver,.048,.96,.048,side*.41,0,z)
    for(let j=0;j<9;j++) box(root,ink,.024,.012,.51,side*.432,-.32+j*.032,0)
    drum(root,ink,.135,.24,side*.49,.1,0).rotation.z=tau/4
    rod(root,gold,.006,[side*.35,.51,-.25],[side*.49,1.04,-.26])
  }
  drum(root,gold,.29,.11,0,-.595,0)
  part(root,new T.CylinderGeometry(.14,.23,.2,32),silver,0,-.75,0)
  drum(root,ink,.213,.01,0,-.85,0)
  const wings=[]
  for(const side of [-1,1]){
    const wing=add(root,new T.Group(),side*.58,.1,0)
    wing.name=side<0?'Port':'Starboard'
    wings.push(new T.QuaternionKeyframeTrack(wing.name+'.quaternion',[0,.7,2.6,3.6,5.5,6.2],
      [0,0,1.5,1.5,0,0].flatMap(a=>[0,side*sin(a/2),0,cos(a/2)])))
    for(const y of [-1,1]) rod(wing,silver,.024,[0,0,0],[side*.22,y*.35,0])
    for(let j=0;j<2;j++){
      const x=side*(.61+j*.85)
      box(wing,silver,.83,1.24,.05,x,0,0)
      for(const z of [-1,1]) part(wing,new T.PlaneGeometry(.792,1.203),panels,x,0,z*.026).rotation.y=z<0?Math.PI:0
      for(const y of [-.46,.46]) box(wing,gold,.08,.13,.07,x+side*.412,y,0)
    }
  }
  drum(root,ink,.18,.18,0,.63,0)
  const pivot=add(root,new T.Group(),0,.72,0)
  pivot.name='Azimuth'
  const dish=add(pivot,new T.Group())
  dish.rotation.x=.77
  const profile = Array.from({length:19},(_,i)=>new T.Vector2(i*.033,(i/18)**2*.16))
  const shell=profile.concat(profile.slice().reverse().map(v=>new T.Vector2(v.x,v.y-.02)))
  part(dish,new T.LatheGeometry(shell,64),finish(0xf0f3fa))
  part(dish,new T.TorusGeometry(.594,.014,10,64),silver,0,.15,0).rotation.x=tau/4
  for(let i=0;i<3;i++) rod(dish,ink,.012,[.5*cos(i*tau/3),.12,.5*sin(i*tau/3)],[0,.48,0])
  drum(dish,gold,.08,.125,0,.48,0)
  drum(dish,ink,.064,.02,0,.55,0)
  const track=new T.QuaternionKeyframeTrack('Azimuth.quaternion',[0,1,3,4],
    [0,-1.06,1.06,0].flatMap(a=>[0,sin(a/2),0,cos(a/2)]))
  const animations=[new T.AnimationClip('Deploy',-1,wings),new T.AnimationClip('Track',-1,[track])]
  return JSON.stringify(await new GLTFExporter().parseAsync(root,{animations}))
}

// Compact sampler with a separate mapped display and a printed faceplate.
async function pulse() {
  const root=new T.Group(), body=add(root,new T.Group())
  body.rotation.x=-.58
  body.rotation.y=.22
  const ivory=finish(0xf4ebdd), slate=finish(0x353844), lilac=finish(0x9485ff)
  const mint=finish(0x5ee0bb), white=finish(0xffffff), screen=finish(0xffffff)
  box(body,slate,.26,.31,.044,0,0,0,.018)
  box(body,ivory,.262,.311,.035,0,0,.016,.015)
  box(body,ink,.156,.073,.006,-.032,.096,.034,.003)
  const lcd=surface(768,320,c=>{
    c.fillStyle='#102337'
    c.fillRect(0,0,768,320)
    c.fillStyle='#34506b'
    for(let i=0;i<768;i+=32) c.fillRect(i,0,1,320)
    for(let i=0;i<320;i+=32) c.fillRect(0,i,768,1)
    c.font='bold 30px monospace'
    c.fillStyle='#7cffe0'
    c.fillText('01   PULSE                    128 BPM',28,46)
    for(let i=0;i<180;i++) {
      const amp=5+Math.abs(sin(i*.93)*cos(i*.17))*96*(.4+.6*cos(i*.042)**2)
      c.fillRect(23+i*4,163-amp,3,amp*2)
    }
    c.fillStyle='#ae94ff'
    for(let i=0;i<16;i++) c.fillRect(24+i*45,278,39,i%4?6:16)
  })
  screen.map=lcd
  part(body,new T.PlaneGeometry(.145,.06),screen,-.032,.096,.0372)
  const print=finish(0xffffff)
  print.map=surface(1024,104,(c)=>{
    c.fillStyle='#f4ebdd'
    c.fillRect(0,0,1024,104)
    c.fillStyle='#272d39'
    c.font='bold 45px sans-serif'
    c.fillText('PULSE   /   16',4,68)
    c.font='bold 28px monospace'
    c.fillText('POLYPHONIC SAMPLER',650,67)
  })
  part(body,new T.PlaneGeometry(.219,.022),print,0,.043,.0336)
  for(let j=0;j<4;j++) for(let i=0;i<4;i++){
    const x=-.089+i*.041,y=.009-j*.041
    box(body,slate,.04,.04,.004,x,y,.034,.002)
    box(body,[3,5,12].includes(j*4+i)?mint:[1,6,7,9,15].includes(j*4+i)?lilac:white,.036,.036,.012,x,y,.041,.005)
  }
  for(let i=0;i<4;i++){
    const y=.104-i*.054, r=i===0?.029:.019
    drum(body,ink,r+.002,.006,.079,y,.035).rotation.x=tau/4
    drum(body,i===0?lilac:slate,r,.023,.079,y,.048).rotation.x=tau/4
    box(body,white,.003,r*.48,.001,.079,y+r*.63,.060)
  }
  for(let i=0;i<9;i++) box(body,slate,.005,.027,.002,.058+i*.006,-.105,.033,.001)
  for(const x of [-.117,.117]) for(const y of [-.139,.139])
    drum(body,slate,.003,.002,x,y,.033).rotation.x=tau/4
  const files={}, lines=[]
  for(const [name,m] of Object.entries({ivory,slate,lilac,mint,white,ink,screen,print})){
    m.name=name
    lines.push('newmtl '+name,'Kd '+m.color.clone().convertLinearToSRGB().toArray().join(' '),'Ks 0.13 0.13 0.13','Ns 42')
    if(m.map){
      const path='textures/'+name+'.png'
      lines.push('map_Kd '+path)
      files[path]=new Uint8Array(await (await new Promise(f=>m.map.image.toBlob(f))).arrayBuffer())
    }
  }
  root.updateMatrixWorld()
  const mesh=new OBJExporter().parse(root).replace(/-?\d+\.\d+(?:e[+-]?\d+)?/gi,n=>Number(n).toFixed(6))
  return archive({...files,'Pulse.mtl':strToU8(lines.join('\n')),'Pulse.obj':strToU8('mtllib Pulse.mtl\n'+mesh)})
}

// A continuous shell, including the lip, bottom and inner floor. Z up, millimetres.
function helix() {
  const positions=[], indices=[], n=160, steps=52
  for(let layer=0;layer<=2*steps+1;layer++){
    const inside=layer>steps
    const t=(inside?2*steps+1-layer:layer)/steps
    const height=inside?4+146*t:150*t
    for(let i=0;i<n;i++){
      const a=i*tau/n
      const radius=35+16*sin(t*tau*.95+.14)+3.2*cos(a*16-17*t)-(inside?3.8:0)
      positions.push(radius*cos(a),radius*sin(a),height)
      if(layer){
        const j=(layer-1)*n+i, k=(layer-1)*n+(i+1)%n
        indices.push(j,k,k+n,j,k+n,j+n)
      }
    }
  }
  const end=(2*steps+1)*n, base=positions.length/3
  positions.push(0,0,0,0,0,4)
  for(let i=0;i<n;i++){
    const k=(i+1)%n
    indices.push(base,k,i,base+1,end+i,end+k)
  }
  const geometry=new T.BufferGeometry()
  geometry.setAttribute('position',new T.Float32BufferAttribute(positions,3))
  geometry.setIndex(indices)
  return new STLExporter().parse(new T.Mesh(geometry),{binary:true})
}

// RGB survey of a fictional crater lake. No faces or texture lookup.
function caldera() {
  const n=320
  const header=strToU8('ply\nformat binary_little_endian 1.0\nelement vertex '+(n*n)+'\nproperty float x\nproperty float y\nproperty float z\nproperty uchar red\nproperty uchar green\nproperty uchar blue\nend_header\n')
  const bytes=new Uint8Array(header.length+n*n*15), view=new DataView(bytes.buffer)
  bytes.set(header)
  let offset=header.length
  const palette=[0x034963,0x09d6e1,0xcfe6b6,0x4ba08e,0x247967,0x466774,0x816a7e,0xaea2ab,0xf8fcff].map(c=>new T.Color(c))
  function terrain(x,z){
    const a=Math.atan2(x,z),r=Math.hypot(x,z)+.044*sin(a*3)+.02*cos(a*9)
    const ridge=.48+.15*sin(4*a)+.14*cos(3*a)+.05*cos(10*a)
    let h=ridge*Math.exp(-(((r-.43)/(r<.43?.12:.28))**2))
    for(let f=14;f<300;f*=2) h+=.83/f*sin(x*f+cos(z*f)) * cos(z*f+sin(x*f))
    return h+.04
  }
  for(let i=0;i<n;i++) for(let j=0;j<n;j++){
    const x=i*2/n-1,z=j*2/n-1,h=terrain(x,z)
    const t=Math.min(7.999,h<.145?Math.max(0,h*10):2+(h-.145)*9)
    const color=palette[Math.floor(t)].clone().lerp(palette[Math.floor(t)+1],t%1)
    if(h>.145) color.multiplyScalar(Math.max(.28,Math.min(1.3,.9+(terrain(x+.008,z-.008)-h)*31)))
    color.convertLinearToSRGB()
    for(const f of [x,Math.max(.145,h),z]) { view.setFloat32(offset,f,true); offset+=4 }
    for(const channel of color.toArray()) bytes[offset++]=Math.min(255,Math.round(channel*255))
  }
  return bytes
}

function lumen() {
  const root=new T.Scene(), jade=finish(0x20a88e,.32,.22), ivory=finish(0xfff2d5)
  drum(root,ink,.096,.009,0,.0045,0,64)
  drum(root,jade,.102,.018,0,.016,0,64)
  drum(root,gold,.098,.004,0,.027,0,64)
  drum(root,jade,.095,.009,0,.033,0,64)
  drum(root,ink,.031,.042,0,.054,0)
  drum(root,gold,.012,.014,.063,.042,.01)
  const joints=[[0,.076],[-.108,.288],[.098,.403]]
  for(let i=0;i<3;i++){
    const [x,y]=joints[i]
    drum(root,jade,.025,.061,x,y,0).rotation.x=tau/4
    drum(root,gold,.015,.069,x,y,0).rotation.x=tau/4
    drum(root,ink,.006,.071,x,y,0).rotation.x=tau/4
    if(!i) continue
    const [px,py]=joints[i-1]
    for(const z of [-.018,.018]) for(const dy of [-.011,.011])
      rod(root,gold,.004,[px,py+dy,z],[x,y+dy,z])
  }
  const shade=add(root,new T.Group(),.098,.403,0)
  shade.rotation.z=.42
  drum(shade,jade,.037,.056,0,-.04,0)
  drum(shade,gold,.038,.006,0,-.046,0)
  const line=Array.from({length:24},(_,i)=>new T.Vector2(.112*sin(i*tau/92),.096*cos(i*tau/92)-.147))
  part(shade,new T.LatheGeometry(line,64),jade)
  part(shade,new T.LatheGeometry(line.slice().reverse(),64),ivory,0,-.002,0)
  part(shade,new T.TorusGeometry(.112,.003,10,64),gold,0,-.147,0).rotation.x=tau/4
  const opal=finish(0xffefd9)
  opal.emissive.setHex(0xffd999).multiplyScalar(.45)
  part(shade,new T.SphereGeometry(.054,36,24),opal,0,-.119,0)
  root.updateMatrixWorld()
  return new USDZExporter().parseAsync(root,{quickLookCompatible:true})
}

// Five separate parts with core 3MF base materials. Weld shared vertices before serialization.
function gearset() {
  const objects=[],items=[]
  function gear(name,teeth,phase,x,y,depth,material,ring=false) {
    const outline=new T.Shape(), teethPath=ring?new T.Path():outline
    if(ring) { outline.absarc(0,0,63,0,tau); outline.holes.push(teethPath) }
    for(let i=0;i<teeth;i++) for(const [u,dr] of [[-.34,-1.85],[-.17,1.35],[.17,1.35],[.34,-1.85]]){
      const a=(i+u+phase)*tau/teeth,r=teeth*1.5+dr*(ring?-1:1)
      if(i===0 && u===-.34) teethPath.moveTo(r*cos(a),r*sin(a))
      else teethPath.lineTo(r*cos(a),r*sin(a))
    }
    teethPath.closePath()
    function bore(cx,cy,r){
      const path=new T.Path()
      path.absarc(cx,cy,r,0,tau,true)
      outline.holes.push(path)
    }
    if(ring){
      for(let i=0;i<12;i++) bore(59*cos(i*tau/12),59*sin(i*tau/12),1.65)
    }else{
      bore(0,0,5)
      for(let i=0;i<6;i++) bore(10*cos(i*tau/6),10*sin(i*tau/6),2.45)
    }
    const geo=new T.ExtrudeGeometry(outline,{depth,curveSegments:10,bevelEnabled:false})
    const p=geo.attributes.position, map=new Map(),vertices=[],triangles=[]
    const id=objects.length+2
    function index(i){
      const v=[p.getX(i)+x,p.getY(i)+y,p.getZ(i)].map(f=>+f.toFixed(4))
      const key=v.join()
      if(!map.has(key)){
        map.set(key,vertices.length)
        vertices.push('<vertex x="'+v[0]+'" y="'+v[1]+'" z="'+v[2]+'"/>')
      }
      return map.get(key)
    }
    for(let i=0;i<p.count;i+=3){
      const a=index(i),b=index(i+1),c=index(i+2)
      if(a!==b && b!==c && c!==a) triangles.push('<triangle v1="'+a+'" v2="'+b+'" v3="'+c+'"/>')
    }
    objects.push('<object id="'+id+'" name="'+name+'" type="model" pid="1" pindex="'+material+'"><mesh><vertices>'+vertices.join('')+'</vertices><triangles>'+triangles.join('')+'</triangles></mesh></object>')
    items.push('<item objectid="'+id+'"/>')
  }
  gear('Ring',36,0,0,0,10,0,true)
  gear('Sun',12,0,0,0,15,1)
  for(let i=0;i<3;i++) gear('Planet'+i,12,.5,36*cos(i*tau/3),36*sin(i*tau/3),12,2)
  const bases='<basematerials id="1"><base name="Slate" displaycolor="#516686"/><base name="Lime" displaycolor="#B6F861"/><base name="Ice" displaycolor="#A9CFFF"/></basematerials>'
  return archive({
    '[Content_Types].xml':strToU8('<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="model" ContentType="application/vnd.ms-package.3dmanufacturing-3dmodel+xml"/></Types>'),
    '_rels/.rels':strToU8('<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Target="/3D/3dmodel.model" Id="rel0" Type="http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"/></Relationships>'),
    '3D/3dmodel.model':strToU8('<model unit="millimeter" xml:lang="en-US" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02"><resources>'+bases+objects.join('')+'</resources><build>'+items.join('')+'</build></model>')
  })
}

export const models={Satellite:satellite,Pulse:pulse,Helix:helix,Caldera:caldera,Lumen:lumen,Gearset:gearset}
