// Verify bundled models directly with Orbit's renderer. Pass --generate to recreate the six new files and thumbnails.
// Run from the repository root with desktop and showcase dependencies installed.
import {chromium} from 'playwright-core'
import {readFile,writeFile} from 'node:fs/promises'
import assert from 'node:assert/strict'

const generate=process.argv.includes('--generate')
const samples=JSON.parse(await readFile('desktop/public/samples.json'))
const browser=await chromium.launch(process.env.CHROME_PATH?{executablePath:process.env.CHROME_PATH}:{channel:'chrome'})
try {
  const page=await browser.newPage()
  page.on('pageerror',e=>console.error(e))
  await page.route('**/*',async route=>{
    const {pathname:path,hostname}=new URL(route.request().url())
    if(hostname!=='orbit.test') return route.abort()
    if(path==='/') return route.fulfill({contentType:'text/html',body:`
      <script type="importmap">{"imports":{"three":"/three/build/three.module.js","three/addons/":"/three/examples/jsm/","fflate":"/fflate/esm/browser.js"}}</script>
      <div style="width:640px;height:480px"><canvas style="width:100%;height:100%"></canvas></div>`})
    const src=path==='/models.mjs'?'showcase':path.startsWith('/src/')?'desktop':/^\/(three|fflate)\//.test(path)?'desktop/node_modules':'desktop/public'
    return route.fulfill({path:src+path,contentType:path.endsWith('js')?'text/javascript':'application/octet-stream'})
  })
  await page.goto('https://orbit.test/')
  await page.evaluate(async()=>{
    const {Viewer}=await import('/src/viewer.js')
    window.viewer=new Viewer(document.querySelector('canvas'))
    viewer.renderer.setAnimationLoop(null)
  })
  for(const sample of samples){
    const {file,name,thumbnail}=sample
    if(generate && file.startsWith('samples/')){
      const raw=await page.evaluate(async name=>{
        const {models}=await import('/models.mjs')
        const blob=new Blob([await models[name]()])
        return new Promise(resolve=>{
          const reader=new FileReader()
          reader.onload=()=>resolve(reader.result.split(',')[1])
          reader.readAsDataURL(blob)
        })
      },name)
      await writeFile('desktop/public/'+file,Buffer.from(raw,'base64'))
    }
    const result=await page.evaluate(async({file,name})=>{
      const blob=await (await fetch('/'+file)).blob()
      const stats=await viewer.load([{name:file.split('/').pop(),blob}])
      const {model,camera,renderer,scene,clips}=viewer
      viewer.playing=false
      for(const clip of clips){
        viewer.setQueue([clip.id])
        const pose=()=>{
          const data=[]
          model.updateMatrixWorld(true)
          model.traverse(o=>data.push(...o.matrixWorld.elements))
          return data.join()
        }
        viewer.seekRun(0)
        const first=pose()
        viewer.seekRun(clip.duration*.42)
        if(first===pose()) throw Error(name+' / '+clip.name+' does not move')
        viewer.seekRun(0)
      }
      let maps=0
      model.traverse(o=>{
        for(const m of [].concat(o.material||[])){
          if(m.map?.image?.width>0) maps++
        }
      })
      if(name==='Gearset'||name==='Caldera'){
        camera.position.sub(viewer.controls.target).normalize().setY(name==='Gearset'?1.45:.83)
          .setLength(viewer.extent.getSize(camera.position.clone()).length()*1.6).add(viewer.controls.target)
        camera.lookAt(viewer.controls.target)
      }
      renderer.render(scene,camera)
      return {stats,maps,animations:clips.map(c=>c.name),image:renderer.domElement.toDataURL('image/webp',.93)}
    },sample)
    const {stats,maps,animations,image}=result
    console.log(name,stats.format,stats.vertices,'vertices',stats.triangles,'triangles',stats.materials,'materials',maps,'mapped',animations)
    assert(stats.vertices>0 && (stats.materials>0 || name==='Helix'))
    if(name==='Satellite'){assert.deepEqual(animations,['Deploy','Track']);assert(maps>0)}
    if(name==='Pulse') assert.equal(maps,2)
    if(name==='Gearset') assert.equal(stats.meshes,5)
    if(name==='Caldera') assert.equal(stats.vertices,102400)
    if(generate && file.startsWith('samples/')) await writeFile('desktop/public/'+thumbnail,Buffer.from(image.split(',')[1],'base64'))
    assert((await readFile('desktop/public/'+thumbnail)).length>1000)
  }
} finally {await browser.close()}
