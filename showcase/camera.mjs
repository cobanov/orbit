// Original Orbit rangefinder. Run with node showcase/camera.mjs after npm ci in desktop/.
// Requires Chrome and playwright-core. Generate with no imported assets or fonts.
import { writeFile } from 'node:fs/promises'
import { createServer } from 'node:http'
import { readFile } from 'node:fs/promises'
import { chromium } from 'playwright-core'

async function camera() {
  const T = await import('three')
  const {RoundedBoxGeometry} = await import('/examples/jsm/geometries/RoundedBoxGeometry.js')
  const {GLTFExporter} = await import('/examples/jsm/exporters/GLTFExporter.js')
  const {mergeGeometries,mergeVertices} = await import('/examples/jsm/utils/BufferGeometryUtils.js')
  const root = new T.Group(), lens = new T.Group()
  root.name = 'Orbit35'
  lens.name = 'Optics'
  root.add(lens)
  const mat = (color,metalness=0,roughness=.45,map=null) => new T.MeshStandardMaterial({color,metalness,roughness,map})
  const ink = mat(0x15171c,.32), rubber=mat(0x131418), black=mat(0x06070c), metal=mat(0x99999b,.87,.29)
  const graphite=mat(0x34393e,.26,.43), ivory=mat(0xfbf4e5,.28,.33), steel=mat(0x44474a,.8,.28)
  const pearl=mat(0xebe6dd,.75,.32), red=mat(0xaffb32), teal=mat(0x0d3140,.4,.13)
  function paint(w,h,draw) {
    const c=document.createElement('canvas')
    c.width=w; c.height=h
    draw(c.getContext('2d'),w,h)
    const map=new T.CanvasTexture(c)
    map.colorSpace=T.SRGBColorSpace
    return mat(0xffffff,0,.45,map)
  }
  const label=(msg,bg,fg,size=88)=>paint(512,128,(c,w,h)=>{
    c.fillStyle=bg; c.fillRect(0,0,w,h)
    c.fillStyle=fg; c.font='bold '+size+'px Arial'; c.textAlign='center'; c.textBaseline='middle'
    c.fillText(msg,w/2,h/2+5)
  })
  let group = root
  function part(g,m,x,y,z) {
    const p=new T.Mesh(g,m); p.position.set(x,y,z);group.add(p);return p
  }
  const box=(x,y,z,w,h,d,r,m)=>part(new RoundedBoxGeometry(w,h,d,r>.05?3:1,r),m,x,y,z)
  const plate=(x,y,z,w,h,m)=>part(new T.PlaneGeometry(w,h),m,x,y,z)
  const disc=(x,y,z,r,d,m,vertical=false)=>{
    const p=part(new T.CylinderGeometry(r,r,d,r>.4?80:32),m,x,y,z)
    if(!vertical)p.rotation.x=Math.PI/2
    return p
  }
  const ring=(x,y,z,r,t,m)=>part(new T.TorusGeometry(r,t,8,80),m,x,y,z)
  // Enamel shell, brushed aluminium caps, rubber grip and the film door.
  box(0,0,0,3.64,2.06,1.09,.17,ink)
  box(0,-.14,0,3.69,1.53,1.12,.16,graphite)
  box(0,-.951,0,3.65,.182,1.11,.075,pearl)
  box(0,.819,0,3.68,.449,1.125,.102,ivory)
  box(0,-.137,-.559,3.39,1.24,.055,.026,ink)
  box(.21,-.15,-.595,2.08,1.09,.06,.027,black)
  plate(.21,-.15,-.628,1.67,.8,label('O R B I T    /    35','#121317','#d0c8b8',55)).rotation.y=Math.PI
  for(let i=0;i<8;i++)box(-1.28+i*.06,-.14,-.6,.026,1,.035,.012,steel)
  for(const sign of [-1,1]){
    box(sign*1.836,.39,0,.105,.207,.2,.04,steel)
    ring(sign*1.938,.39,0,.082,.023,metal)
    for(const y of [.48,-.73])disc(sign*1.61,y,.565,.032,.013,steel)
  }
  box(-1.355,-.116,.515,.68,1.456,.4,.18,rubber)
  for(let i=-4;i<=4;i++)box(-1.34+i*.045,-.105,.714,.019,1.14,.018,.008,steel)
  // Finder, flash diffuser and light meter.
  box(1.227,.787,.57,.855,.414,.13,.062,ink)
  box(1.235,.79,.643,.58,.295,.055,.024,steel)
  box(1.235,.79,.673,.493,.244,.026,.012,teal)
  box(1.13,.824,.69,.165,.046,.008,.003,metal)
  box(-.028,.788,.578,.88,.35,.078,.037,ink)
  box(-.028,.788,.62,.773,.259,.03,.014,pearl)
  for(let i=-8;i<=8;i++)box(-.028+i*.043,.788,.638,.02,.226,.02,.007,ivory)
  disc(.591,.798,.574,.112,.05,steel); disc(.591,.798,.61,.086,.04,teal)
  plate(-1.062,.82,.564,.99,.265,label('orbit 35','#fbf4e5','#15161a',115))
  disc(1.394,.32,.57,.119,.046,pearl); disc(1.394,.32,.6,.086,.032,red)
  // Knurled dials and shutter release.
  for (const [x,r,col] of [[-1.23,.344,ink],[1.157,.316,pearl],[-.535,.206,metal]]) {
    disc(x,1.064,0,r+.024,.067,steel,true)
    disc(x,1.17,0,r,.169,col,true)
    disc(x,1.259,0,r*.8,.015,col===ink?steel:ivory,true)
    for(let i=0;i<40;i++) {
      const a=i*Math.PI/20
      const p=part(new T.BoxGeometry(.018,.127,.02),col===ink?steel:metal,x+r*Math.sin(a),1.172,r*Math.cos(a))
      p.rotation.y=a
    }
    if (r<.25) disc(x,1.29,0,r*.72,.076,red,true)
    else for(let i=0;i<12;i++) {
      const a=i*Math.PI/6
      part(new T.BoxGeometry(.016,.005,.06),i===0?red:metal,x+r*.644*Math.sin(a),1.27,r*.644*Math.cos(a)).rotation.y=a
    }
  }
  const x=.095,y=-.133
  for (const [z,r,d,m] of [[.59,.914,.074,ink],[.647,.897,.072,pearl],[.71,.826,.113,steel],[.855,.785,.22,rubber],[.963,.78,.035,red],[1.04,.751,.16,ink],[1.16,.714,.17,steel],[1.35,.67,.32,ink]])disc(x,y,z,r,d,m)
  group=lens
  disc(x,y,1.243,.808,.351,ink)
  for (let i=0;i<112;i++){
    const a=i*Math.PI/56
    part(new T.BoxGeometry(.023,.033,.295),rubber,x+Math.sin(a)*.811,y+Math.cos(a)*.811,1.24).rotation.z=-a
  }
  for (const [z,r,d,m] of [[1.437,.806,.051,metal],[1.479,.788,.071,ink],[1.53,.781,.054,black],[1.562,.752,.02,ink]]) disc(x,y,z,r,d,m)
  ring(x,y,1.57,.749,.012,steel)
  ring(x,y,1.57,.55,.009,metal)
  const optics=paint(1024,1024,c=>{
    c.translate(512,512)
    c.fillStyle='#111317';c.fillRect(-512,-512,1024,1024)
    for(const [msg,off] of [['O R B I T   •   O P T I C S',0],['3 5 m m     1 : 1 . 8',Math.PI]]){
      c.save();c.fillStyle='#f9f5df';c.font='bold 39px Arial';c.textAlign='center'
      c.rotate(off-(msg.length-1)*.03)
      for(const l of msg){c.fillText(l,0,-424);c.rotate(.06)}
      c.restore()
    }
    for(const i of [-1,1]){
      c.beginPath();c.arc(i*443,0,13,0,Math.PI*2)
      c.fillStyle='#c0f769';c.fill()
    }
    const grad=c.createRadialGradient(20,-43,12,0,0,367)
    for (const [p,col] of [[0,'#030812'],[.45,'#090e17'],[.54,'#182440'],[.57,'#111624'],[.75,'#224b57'],[.79,'#102232'],[.91,'#090e16'],[1,'#23252a']])grad.addColorStop(p,col)
    c.fillStyle=grad;c.beginPath();c.arc(0,0,367,0,Math.PI*2);c.fill()
    for(const [x,y,r,s,col] of [[-165,-167,155,56,'#a1eaf583'],[-120,-106,75,25,'#cffaffaf'],[168,182,132,51,'#9976ff75'],[76,87,47,21,'#ffa4819c']]){
      c.fillStyle=col;c.beginPath();c.ellipse(x,y,r,s,-.76,0,Math.PI*2);c.fill()
    }
  })
  part(new T.CircleGeometry(.74,96),optics,x,y,1.578)
  // Batch each rigid material to keep the sample usable on older phones.
  for(const node of [root,lens]){
    const batches=new Map()
    for(const p of [...node.children]){
      if(!p.isMesh)continue
      p.updateMatrix()
      const g=p.geometry.index?p.geometry.toNonIndexed():p.geometry
      g.applyMatrix4(p.matrix)
      if(!batches.has(p.material))batches.set(p.material,[])
      batches.get(p.material).push(g);node.remove(p)
    }
    for(const [m,gs] of batches)node.add(new T.Mesh(mergeVertices(mergeGeometries(gs)),m))
  }
  const q=(a,axis='y')=>new T.Quaternion().setFromAxisAngle(new T.Vector3(...(axis==='y'?[0,1,0]:[0,0,1])),a).toArray()
  const times=[0,.55,1.15,1.65,2.4,3,3.6,4.2]
  const focus=new T.AnimationClip('Focus',-1,[
    // Track the extended lens so it stays inside the portrait crop.
    new T.VectorKeyframeTrack('Orbit35.position',times,[0,.055,.24,.30,.30,.24,.055,0].flatMap(x=>[x,0,0])),
    new T.VectorKeyframeTrack('Optics.position',times,[0,.05,.44,.49,.49,.44,.05,0].flatMap(z=>[0,0,z])),
    new T.QuaternionKeyframeTrack('Orbit35.quaternion',times,[0,-.11,-.39,-.46,-.46,-.35,-.08,0].flatMap(a=>q(a)))])
  const turn=new T.AnimationClip('Spin',-1,[new T.QuaternionKeyframeTrack('Orbit35.quaternion',[0,1.5,3,4.5,6],[0,1,2,3,4].flatMap(i=>q(i*Math.PI/2)))])
  const buffer=await new GLTFExporter().parseAsync(root,{binary:true,animations:[focus,turn]})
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
  const data=await page.evaluate(camera)
  await writeFile('App/Samples/Camera.glb',Buffer.from(data.split(',')[1],'base64'))
} finally {await browser.close();server.close()}
