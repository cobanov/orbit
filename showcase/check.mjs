import assert from 'node:assert/strict'
import { chromium } from 'playwright-core'
const base = process.env.ORBIT_URL || 'http://127.0.0.1:5199'
const browser = await chromium.launch(process.env.CHROME_PATH ? {executablePath:process.env.CHROME_PATH} : {channel:'chrome'})
const errors = []
try {
  const page = await browser.newPage({viewport:{width:1200,height:790},reducedMotion:'reduce'})
  const watch = p => {
    p.on('pageerror',e=>errors.push(e.message))
    p.on('response',r=>{if(r.status()>=400)errors.push(r.url())})
    p.on('request',r=>{
      const url = new URL(r.url())
      if (/^https?:/.test(url.protocol) && url.origin !== new URL(base).origin) errors.push(url.hostname)
    })
  }
  watch(page)
  await page.goto(base+'/',{waitUntil:'networkidle'})
  const button=name=>page.getByRole('button',{name,exact:true})
  await button('Play').waitFor({timeout:20000})
  for(const width of [320,360,390,540,577,584,585,640,768,860,861,920,1024,1060,1280,1440]){
    await page.setViewportSize({width,height:920})
    await page.waitForTimeout(240)
    const shape=await page.evaluate(()=>{
      const box=s=>document.querySelector(s).getBoundingClientRect()
      const demo=box('#demo'), panel=box('.modes')
      return [document.documentElement.scrollWidth, Math.round(panel.bottom-demo.bottom),Math.round(box('.ss-stage').height-demo.height),Math.round(panel.x-demo.x)]
    })
    console.log(width,shape)
    assert(shape[0]===width && shape[1]<0 && Math.abs(shape[2])<2 && shape[3]>0)
    if(width===390){
      await page.locator('.compact summary').click()
      await page.locator('.compact a[href="/#formats"]').click()
      assert.equal(await page.locator('.compact').getAttribute('open'),null)
      await page.evaluate(()=>scrollTo(0,0))
    }
  }
  for(const name of ['Clay','Wireframe','Material']){
    await button(name).click()
    assert.equal(await button(name).getAttribute('aria-pressed'),'true')
  }
  await button('Play').click()
  await button('Pause').click()
  const canvas=page.locator('canvas')
  const before=await canvas.screenshot()
  await canvas.press('ArrowLeft')
  await page.waitForTimeout(380)
  assert(!before.equals(await canvas.screenshot()))
  await button('Reset view').click()
  assert.equal(await page.locator('#formats tr').count(),5)
  assert.equal(await page.locator('.platforms li svg').count(),4)
  assert.equal(await page.locator('.author a').first().textContent(),'Mert Cobanov')
  await page.locator('a[href="/app/?open=turbine"]').click()
  await page.waitForSelector('canvas.shown')
  assert.equal(await page.evaluate(()=>window.orbitViewer.stats.triangles),71884)
  for(const mode of ['Clay','Wireframe','Material']){
    await button(mode).click()
    assert.equal(await page.evaluate(()=>window.orbitViewer.mode),mode)
  }
  await button('Camera angle').click()
  await page.getByRole('menuitem',{name:'Top',exact:true}).click()
  assert.equal(await page.evaluate(()=>window.orbitViewer.direction),'Top')
  await button('Info').click()
  await page.setViewportSize({width:390,height:844})
  await button('Done').click()
  await page.waitForTimeout(500)
  assert(await page.evaluate(()=>{
    const v=window.orbitViewer
    return v.canvas.clientWidth===390 && v.camera.position.distanceTo(v.home.position)<.001
  }))
  // Small RGB fixtures encoded with Google Draco. Both geometries contain
  // three positions and a mid-green channel encoded as an unsigned byte.
  const triangle='RFJBQ08CAgEBAAAAAwEBAQAAAQf/AREBAQAC/wAAAAAAAQAJAwAAAAECAgMAAQEAAIA/AAAAAAAAAAAAAAAAAACAPwAAAAAAAAAAAAAAAAAAAAABAQEACQdVFROtKgP1b4EA/wAA/wEhAAAAAP8AAAA='
  const cloud='RFJBQ08CAwAAAAADAAAAAQIACQMAAAICAwABAAEAAAAAAAAAAAAAAAAAAIA/AAAAAAAAAAAAAAAAAACAPwAAAAAAAQEACQNVFRetKgMEcIER+AcA+A8AAAAAAP8AAAA='
  const draco = await page.evaluate(async ({triangle,cloud})=>{
    const v=window.orbitViewer
    const glb=await (await fetch('/demo/Turbine.glb')).blob()
    await v.load([{name:'compressed.glb',blob:glb}])
    const result=[v.stats.extensions.includes('KHR_draco_mesh_compression'),v.stats.triangles]
    for(const base64 of [triangle,cloud]){
      const bytes=Uint8Array.from(atob(base64),ch=>ch.charCodeAt(0))
      await v.load([{name:'shape.DRC',blob:new Blob([bytes])}])
      const colors=v.model.geometry.getAttribute('color')
      const green=Math.max(...[0,1,2].map(i=>colors.getY(i)))
      result.push([v.stats.format,v.stats.vertices,v.stats.triangles,!!v.model.isPoints,Math.round(green*1000)])
    }
    return result
  },{triangle,cloud})
  assert.deepEqual(draco,[true,71884,['DRC',3,1,false,216],['DRC',3,0,true,216]])

  // Finish an older load last and ensure Clear removes the active model.
  const race = await page.evaluate(async () => {
    const viewer = window.orbitViewer
    const file = async name => ({name, blob: await (await fetch('/app/samples/'+name)).blob()})
    const older = await file('Helix.stl')
    const newer = await file('Caldera.ply')
    const buffer = await older.blob.arrayBuffer()
    let release
    older.blob.arrayBuffer = () => new Promise(resolve => { release = () => resolve(buffer) })
    const slow = viewer.load([older])
    await viewer.load([newer])
    const active = viewer.model
    release()
    await slow
    const current = viewer.stats.fileName
    viewer.clear()
    return {current, afterClear: viewer.scene.children.includes(active)}
  })
  assert.deepEqual(race, {current:'Caldera.ply', afterClear:false})

  // Simulate Apple's embedded viewer with a missing local file and no native navigation bar.
  const missing = await browser.newPage()
  await missing.addInitScript(() => {
    window.orbitFiles = [{name: 'lost.zip', path: 'imports/0'}]
    window.webkit = {messageHandlers: {closeViewer: {postMessage: () => { window.didClose = true }}}}
  })
  await missing.route('**/imports/0', route => route.fulfill({status:404,body:''}))
  await missing.goto(base+'/app/')
  await missing.getByText('The file could not be read.').waitFor()
  await missing.getByRole('button',{name:'Back',exact:true}).click()
  assert.equal(await missing.evaluate(() => window.didClose), true)
  await missing.close()
  const app=await browser.newPage({locale:'tr-TR',viewport:{width:390,height:844}})
  watch(app)
  // Upgrades must ignore the previous language setting, even on a Turkish device.
  await app.addInitScript(()=>localStorage.setItem('language','tr'))
  await app.goto(base+'/app/')
  await app.getByRole('button',{name:'Open Model'}).waitFor()
  assert.equal(await app.locator('.home').getByText(/Mert Cobanov/).count(),0)
  await app.getByRole('button',{name:'Settings'}).click()
  assert(await app.locator('.dialog').getByText('Mert Cobanov',{exact:true}).isVisible())
  assert.deepEqual(await app.locator('.dialog .creator a').evaluateAll(links=>links.map(a=>a.href)),
    ['https://x.com/mertcobanov','https://github.com/cobanov','mailto:mertcobanov@gmail.com'])
  assert.equal(await app.locator('.dialog select').count(),0)
  await app.getByRole('button',{name:'Done'}).click()
  assert.equal(await app.locator('html').getAttribute('lang'),'en')
  await app.locator('.samples .card').nth(7).waitFor()
  assert.equal(await app.locator('.samples .card').count(),8)
  for(const name of ['privacy','support','license']){
    await app.goto(base+'/'+name+(process.env.ORBIT_URL?'':'.html'))
    assert(await app.evaluate(()=>document.documentElement.scrollWidth<=innerWidth))
  }
  // Exercise the home page handoff with and without browser storage.
  for(const memory of [false,true]){
    const landing=await browser.newPage({viewport:{width:800,height:640}})
    watch(landing)
    if(memory)await landing.addInitScript(()=>Object.defineProperty(window,'indexedDB',{value:undefined}))
    await landing.goto(base+'/',{waitUntil:'networkidle'})
    const model='v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n'
    const name='private-mesh.obj'
    landing.on('request',r=>{
      if(/^https?:/.test(r.url())&&(r.method()!=='GET'||r.url().includes(name)))errors.push(r.url())
    })
    await landing.locator('#model-files').setInputFiles({name:'wrong.txt',mimeType:'text/plain',buffer:Buffer.from('test')})
    await landing.locator('.feedback').getByText(/Choose a 3D model/).waitFor({timeout:5000})
    if(memory){
      await landing.locator('#model-files').setInputFiles({name,mimeType:'text/plain',buffer:Buffer.from(model)})
    } else {
      await landing.evaluate(({model,name})=>{
        const dataTransfer=new DataTransfer()
        dataTransfer.items.add(new File([model],name))
        document.body.dispatchEvent(new DragEvent('drop',{bubbles:true,cancelable:true,dataTransfer}))
      },{model,name})
    }
    const target=memory?landing.frameLocator('#local-viewer'):landing
    await target.locator('canvas.shown').waitFor({timeout:20000})
    assert.equal(await target.locator('.title').textContent(),'private-mesh')
    assert.equal(landing.url(),base+'/app/')
    await landing.goBack()
    await landing.locator('#drop-model:enabled').waitFor()
    await landing.close()
  }
  const still=await browser.newPage({viewport:{width:390,height:750}})
  await still.addInitScript(()=>{HTMLCanvasElement.prototype.getContext=()=>null})
  await still.goto(base+'/')
  await still.locator('.still').waitFor()
  assert(await still.evaluate(()=>document.documentElement.scrollWidth<=innerWidth))
  assert.deepEqual(errors,[])
  console.log('OK')
} finally {await browser.close()}
