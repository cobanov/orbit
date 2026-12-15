import assert from 'node:assert/strict'
import {chromium} from 'playwright-core'
const browser=await chromium.launch(process.env.CHROME_PATH ? {executablePath:process.env.CHROME_PATH} : {channel:'chrome'})
const errors=[]
try {
 const page=await browser.newPage({viewport:{width:1200,height:630},reducedMotion:'reduce'})
 page.on('pageerror',e=>errors.push(e.message))
 page.on('response',r=>{if(r.status()>=400)errors.push(r.url())})
 await page.goto('http://127.0.0.1:5199/',{waitUntil:'networkidle'})
 const button=name=>page.getByRole('button',{name,exact:true})
 await button('Play').waitFor({timeout:12000})
 for(const width of [320,360,390,540,577,768,1024,1060,1280,1440]) {
  await page.setViewportSize({width,height:920})
  await page.waitForTimeout(170)
  const shape=await page.evaluate(()=>{const box=s=>document.querySelector(s).getBoundingClientRect();return [document.documentElement.scrollWidth,box('.clips').bottom-box('#demo').bottom,box('.ss-stage').height-box('#demo').height]})
  console.log(width,shape)
  assert(shape[0]===width && shape[1]<0 && Math.abs(shape[2])<2)

 }
 for(const name of ['Spin','Focus']) {
  await button(name).click()
  assert.equal(await button(name).getAttribute('aria-pressed'),'true')
 }
 await button('Pause').click()
 await button('Play').waitFor()
 const canvas=page.locator('canvas')
 const before=await canvas.screenshot()
 await canvas.press('ArrowLeft')
 await page.waitForTimeout(400)
 assert(!before.equals(await canvas.screenshot()))
 await button('Reset view').click()
 await button('Wireframe').click()
 assert.equal(await button('Wireframe').getAttribute('aria-pressed'),'true')
 const app=await browser.newPage({locale:'tr-TR',viewport:{width:390,height:844}})
 await app.goto('http://127.0.0.1:5199/app/')
 await app.getByRole('button',{name:'Model Aç'}).waitFor()
 await app.getByRole('button',{name:'Ayarlar'}).click()
 await app.locator('select.language').selectOption('en')
 await app.getByRole('button',{name:'Open Model'}).waitFor()
 assert.equal(await app.locator('html').getAttribute('lang'),'en')
 assert.deepEqual(errors,[])
 console.log('OK')
}finally{await browser.close()}
