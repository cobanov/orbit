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
  await page.locator('#formats summary').first().click()
  assert.equal(await page.locator('#formats details[open]').count(),1)
  await page.locator('a[href="/app/?open=turbine"]').click()
  await page.waitForSelector('canvas.shown')
  assert.equal(await page.evaluate(()=>window.orbitViewer.stats.triangles),71884)
  const app=await browser.newPage({locale:'tr-TR',viewport:{width:390,height:844}})
  watch(app)
  await app.goto(base+'/app/')
  await app.getByRole('button',{name:'Model Aç'}).waitFor()
  await app.getByRole('button',{name:'Ayarlar'}).click()
  await app.locator('select.language').selectOption('en')
  await app.getByRole('button',{name:'Open Model'}).waitFor()
  assert.equal(await app.locator('html').getAttribute('lang'),'en')
  assert.equal(await app.locator('.samples .card').count(),2)
  for(const name of ['privacy','support','license']){
    await app.goto(base+'/'+name+(process.env.ORBIT_URL?'':'.html'))
    assert(await app.evaluate(()=>document.documentElement.scrollWidth<=innerWidth))
  }
  const still=await browser.newPage({viewport:{width:390,height:750}})
  await still.addInitScript(()=>{HTMLCanvasElement.prototype.getContext=()=>null})
  await still.goto(base+'/')
  await still.locator('.still').waitFor()
  assert(await still.evaluate(()=>document.documentElement.scrollWidth<=innerWidth))
  assert.deepEqual(errors,[])
  console.log('OK')
} finally {await browser.close()}
