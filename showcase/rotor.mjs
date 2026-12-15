// Original, procedural Orbit demonstrator. Run from repository root after installing desktop and showcase.
import { readFile, writeFile } from 'node:fs/promises'
import { createServer } from 'node:http'
import { chromium } from 'playwright-core'

async function rotor() {
  const T=await import('three')
  const {GLTFExporter}=await import('/examples/jsm/exporters/GLTFExporter.js')
  const {mergeGeometries,mergeVertices}=await import('/examples/jsm/utils/BufferGeometryUtils.js')
  const root=new T.Group(), hub=new T.Group()
  root.name='Turbine'; hub.name='Rotor'; root.add(hub)
  let group=root
  const tau=Math.PI*2
  const mat=(color,metalness=.86,roughness=.31)=>new T.MeshStandardMaterial({color,metalness,roughness})
  const bright=mat(0xe3e6ed,.8,.23), alloy=mat(0xb7bcc5,.86,.33), charcoal=mat(0x323740,.72,.34)
  const ink=mat(0x101216,.4,.42),steel=mat(0x676d76,.78,.31),inside=mat(0x090a0c,0,.74)
  const signal=mat(0xacff12,.11,.33)
  function add(g,m,x=0,y=0,z=0){
    const obj=new T.Mesh(g,m);obj.position.set(x,y,z);group.add(obj);return obj
  }
  // Turn a bevelled hollow cylinder, with hard normal breaks between lathe cuts.
  function ring(r,bore,z,depth,m,b=.005,segments=96,x=0,y=0) {
    b=Math.min(b,depth*.42,(r-bore)*.43)
    const t=depth/2
    const contour=[[bore,-t+b],[bore+b,-t],[r-b,-t],[r,-t+b],[r,t-b],[r-b,t],[bore+b,t],[bore,t-b]]
    const pos=[],ids=[]
    for(let j=0;j<8;j++){
      const k=pos.length/3
      for(let i=0;i<=segments;i++){
        const a=tau*i/segments
        for(const [d,h] of [contour[j],contour[(j+1)%8]])pos.push(d*Math.cos(a),d*Math.sin(a),h)
        const a0=k+i*2
        if(i<segments)ids.push(a0,a0+2,a0+1,a0+2,a0+3,a0+1)
      }
    }
    const g=new T.BufferGeometry()
    g.setAttribute('position',new T.Float32BufferAttribute(pos,3));g.setIndex(ids);g.computeVertexNormals()
    return add(g,m,x,y,z)
  }
  function barrel(r,d,z,m,n=80,x=0,y=0){
    const p=add(new T.CylinderGeometry(r,r,d,n),m,x,y,z)
    p.rotation.x=Math.PI/2
    return p
  }
  function spoke(a,r,w,h,d,z,m){
    const p=add(new T.BoxGeometry(w,h,d),m,r*Math.cos(a),r*Math.sin(a),z)
    p.rotation.z=a
  }
  function repeat(n,cb){ for(let i=0;i<n;i++)cb(tau*i/n,i) }
  function fasteners(n,r,z,size,phase=0){
    repeat(n,(a,i)=>{
      const x=r*Math.cos(a+phase), y=r*Math.sin(a+phase)
      barrel(size*1.22,.008,z,inside,20,x,y)
      ring(size,.49*size,z+.005,.019,steel,.003,16,x,y)
      barrel(.7*size,.005,z+.012,ink,6,x,y)
      barrel(.43*size,.003,z+.014,inside,6,x,y)
    })
  }
  // Rear coupling, annular cooling fins and slotted chassis.
  barrel(.736,.94,-.146,inside)
  ring(.735,.28,-.664,.115,alloy,.016)
  ring(.65,.36,-.725,.04,charcoal)
  ring(.35,.24,-.758,.084,steel,.014)
  ring(.98,.68,-.568,.105,alloy,.013)
  ring(.957,.7,-.494,.046,ink)
  ring(.94,.7,-.454,.035,bright)
  ring(.87,.66,-.18,.54,charcoal,.012)
  repeat(80,a=>spoke(a,.909,.09,.028,.49,-.185,steel))
  for(let i=0;i<5;i++)ring(.976,.82,-.394+.069*i,.024,steel,.004)
  ring(.99,.81,-.048,.078,ink)
  ring(.995,.82,.006,.043,signal,.004)
  ring(1.003,.81,.055,.049,ink)
  // Metal barrel identification strip and engraved calibration marks.
  const c=document.createElement('canvas'); c.width=4096;c.height=192
  const g=c.getContext('2d')
  g.fillStyle='#9ea4ad';g.fillRect(0,0,c.width,c.height)
  for(let k=0;k<4;k++){
    const x=k*1024
    g.fillStyle='#161820';g.font='bold 66px Arial';g.fillText('ORBIT',x+32,106)
    g.font='47px monospace';g.fillText('T–01',x+273,104)
    for(let i=0;i<21;i++)g.fillRect(x+463+i*20,61,i%4?6:11,i%4?37:56)
    g.fillRect(x+942,62,33,33)
  }
  const label=mat(0xffffff,.63,.34)
  label.map=new T.CanvasTexture(c);label.map.colorSpace=T.SRGBColorSpace
  const band=add(new T.CylinderGeometry(.991,.991,.216,128,1,true),label,0,0,.182)
  band.rotation.x=Math.PI/2
  ring(1.008,.84,.302,.041,bright)
  ring(.987,.85,.345,.057,ink)
  ring(1.003,.82,.379,.02,steel)
  ring(1.014,.815,.415,.046,charcoal)
  ring(1.026,.828,.489,.114,alloy,.016,144)
  ring(1.012,.952,.544,.014,bright,.003)
  ring(.95,.849,.542,.014,charcoal,.003)
  ring(.848,.806,.489,.116,bright,.016)
  ring(.823,.796,.326,.215,ink,.006)
  ring(.80,.793,.436,.012,signal)
  fasteners(16,.90,.55,.032)
  repeat(128,(a,i)=>{if(i%8>1&&i%8<7)spoke(a,.901,i%4?.027:.052,.006,.002,.55,alloy)})
  repeat(64,(a,i)=>spoke(a,.983,.031,.009,.003,.552,i%4?steel:ink))
  barrel(.818,.04,.099,inside)
  group=hub
  // Swept airfoils, each with a rounded leading edge and a shaded trailing edge.
  const blade=new T.BufferGeometry(),pos=[],ids=[]
  const rows=18,cols=10,shade=[]
  for(let j=0;j<=rows;j++){
    const u=j/rows,r=.237+.549*u
    for(let k=0;k<=cols;k++){
      const v=k/cols
      const a=.35*u*u-.10*u+.43*v
      const z=.497-.059*u+.019*Math.sin(Math.PI*u)-(.158+.117*u)*v+.053*Math.sin(Math.PI*v)
      pos.push(r*Math.cos(a),r*Math.sin(a),z)
      // The blade root and the area under the next foil receive less light.
      const ao=(.15+.85*Math.pow(1-v,2))*(.36+.64*Math.sin(u*Math.PI)**.42)
      shade.push(ao,ao,ao)
      const l=j*(cols+1)+k
      if(j<rows&&k<cols)ids.push(l,l+cols+1,l+1,l+1,l+cols+1,l+cols+2)
    }
  }
  blade.setAttribute('position',new T.Float32BufferAttribute(pos,3))
  blade.setAttribute('color',new T.Float32BufferAttribute(shade,3))
  blade.setIndex(ids);blade.computeVertexNormals()
  const titanium=mat(0x9098a2,.84,.31)
  titanium.vertexColors=true; titanium.side=T.DoubleSide
  const edge=new T.TubeGeometry(new T.CatmullRomCurve3(Array.from({length:rows+1},(_,i)=>new T.Vector3().fromBufferAttribute(blade.attributes.position,i*(cols+1)))),18,.005,5,false)
  repeat(19,a=>{
    add(blade.clone(),titanium).rotation.z=a
    add(edge.clone(),bright).rotation.z=a
  })
  ring(.275,.08,.337,.38,charcoal,.02)
  ring(.262,.17,.525,.044,alloy,.008)
  ring(.247,.174,.548,.012,bright,.003)
  fasteners(8,.215,.555,.018)
  ring(.18,.125,.561,.044,ink)
  ring(.172,.126,.583,.013,signal,.003)
  ring(.124,.092,.582,.046,steel)
  barrel(.102,.039,.579,inside)
  ring(.095,.057,.60,.042,bright,.006,6)
  barrel(.051,.02,.603,ink,6)
  for(const node of [root,hub]){
    const batches=new Map()
    for(const p of [...node.children]){
      if(!p.isMesh)continue
      p.updateMatrix()
      const g=p.geometry.index?p.geometry.toNonIndexed():p.geometry
      if(!p.material.map)g.deleteAttribute('uv')
      g.applyMatrix4(p.matrix)
      if(!batches.has(p.material))batches.set(p.material,[])
      batches.get(p.material).push(g);node.remove(p)
    }
    for(const [m,gs] of batches)node.add(new T.Mesh(mergeVertices(mergeGeometries(gs)),m))
  }
  const track=new T.QuaternionKeyframeTrack('Rotor.quaternion',[0,1,2,3,4],[0,1,2,3,4].flatMap(i=>[0,0,Math.sin(i*Math.PI/4),Math.cos(i*Math.PI/4)]))
  const buffer=await new GLTFExporter().parseAsync(root,{binary:true,animations:[new T.AnimationClip('Spin',4,[track])]})
  const reader=new FileReader()
  return new Promise(resolve=>{reader.onload=()=>resolve(reader.result);reader.readAsDataURL(new Blob([buffer]))})
}

const server=createServer(async(req,res)=>{
  if(req.url==='/') return res.end('<script type="importmap">{"imports":{"three":"/build/three.module.js"}}</script>')
  if(!/^\/(build|examples)\/[\w./-]+\.js$/.test(req.url)||req.url.includes('..'))return res.writeHead(404).end()
  res.setHeader('Content-Type','text/javascript')
  res.end(await readFile(new URL('../desktop/node_modules/three'+req.url,import.meta.url)))
})
server.listen(0,'127.0.0.1')
const browser=await chromium.launch({channel:'chrome'})
try {
  const page=await browser.newPage()
  await page.goto('http://127.0.0.1:'+server.address().port)
  const data=await page.evaluate(rotor)
  await writeFile('desktop/public/Turbine.glb',Buffer.from(data.split(',')[1],'base64'))
} finally {await browser.close();server.close()}
