// Run from the repo root after exporting the local comparison movies and study tables.
const {chromium}=require('playwright-core'),assert=require('node:assert/strict')
;(async()=>{
 const browser=await chromium.launch({headless:true,channel:'chrome'})
 try{
 const page=await browser.newPage({viewport:{width:1440,height:900}})
 const errors=[]
 page.on('pageerror',e=>errors.push(e.message))
 await page.goto(require('node:url').pathToFileURL(require('node:path').resolve(process.argv[2]||'dist','Motion Review.html')).href)
 page.setDefaultTimeout(5000)
 const nav=page.locator('nav button:enabled')
 assert.equal(await nav.count(),22)
 const frameReport=await page.evaluate(()=>glassStudy.evidence.windowFrames)
 if(frameReport){
   const link=page.locator('#window-frames')
   assert(await link.isVisible())
   assert((await link.textContent()).includes(frameReport.total.toLocaleString('zh-CN')))
   assert.equal(await link.getAttribute('href'),'Window%20Frames.csv')
 }
 const sources=new Set
 for(const b of await nav.all()){
  await b.click()
  for(const c of await page.locator('.tabs button').all()){
   await c.click()
   await page.waitForFunction(()=>document.querySelector('video').readyState>=1,null,{timeout:3200})
   const video=await page.locator('video').evaluate(v=>[v.src,v.duration,v.videoWidth])
   if(!video[2]||!isFinite(video[1]))throw Error(video)
   sources.add(video[0])
  }
 }
 await page.locator('select').selectOption('.25')
 await page.locator('#next').click()
 await page.waitForFunction(()=>document.querySelector('video').currentTime>0)
 await page.locator('#back').click()
 await nav.first().click()
 await page.getByRole('button',{name:'按住并滚动'}).click()
 await page.waitForFunction(()=>document.querySelector('video').duration===8.6)
 const samples=page.locator('#samples button')
 assert.equal(await samples.count(),4)
 for(const theme of [0,4.3]) {
   await page.locator('video').evaluate((v,t)=>v.currentTime=t+.25,theme)
   for(const [i,t] of [1.15,1.60,3.11,3.57].entries()) {
     await samples.nth(i).click()
     await page.waitForFunction(()=>!document.querySelector('video').seeking)
     const current=await page.locator('video').evaluate(v=>v.currentTime)
     assert(Math.abs(current-(theme+t-.05))<=.009)
   }
 }
 await nav.filter({hasText:'Dialog'}).click()
 for(const tab of (await page.locator('.tabs button').all()).slice(0,4)){
   await tab.click()
   await page.waitForFunction(()=>document.querySelector('video').duration===8.8)
   assert.equal(await samples.count(),4)
   for(const [i,t] of [0.74,2.22,5.14,6.62].entries()){
    await samples.nth(i).click()
    await page.waitForFunction(()=>!document.querySelector('video').seeking)
    assert(Math.abs(await page.locator('video').evaluate(v=>v.currentTime)-t)<.009)
   }
 }
 await nav.first().click()
 await page.getByRole('button',{name:'连续拖拽',exact:true}).click()
 await page.waitForFunction(()=>document.querySelector('video').duration===8.6)
 assert.equal(await samples.count(),4)
 for(const theme of [0,4.3]){
   await page.locator('video').evaluate((v,t)=>v.currentTime=t+.25,theme)
   for(const [i,t] of [1.17,1.77,2.39,3.05].entries()){
     await samples.nth(i).click()
     await page.waitForFunction(()=>!document.querySelector('video').seeking)
     assert(Math.abs(await page.locator('video').evaluate(v=>v.currentTime)-(theme+t-.05))<.009)
   }
 }
 await nav.filter({hasText:'Date Reel'}).click()
 await page.waitForFunction(()=>document.querySelector('video').duration===30)
 assert.equal(await samples.count(),5)
 for(const theme of [0,15]){
   await page.locator('video').evaluate((v,t)=>v.currentTime=t+.25,theme)
   for(const [i,t] of [.3,3.45,9.55,10.6,12.54].entries()){
     await samples.nth(i).click()
     await page.waitForFunction(()=>!document.querySelector('video').seeking)
     assert(Math.abs(await page.locator('video').evaluate(v=>v.currentTime)-(theme+t))<.009)
   }
 }
 await nav.filter({hasText:'Button Group'}).click()
 await page.waitForFunction(()=>document.querySelector('video').duration===14)
 assert.equal(await samples.count(),6)
 for(const theme of [0,7]){
   await page.locator('video').evaluate((v,t)=>v.currentTime=t+.25,theme)
   for(const [i,t] of [.2,.88,2.64,4,4.89,5.91].entries()){
     await samples.nth(i).click()
     await page.waitForFunction(()=>!document.querySelector('video').seeking)
     assert(Math.abs(await page.locator('video').evaluate(v=>v.currentTime)-(theme+t-.06))<.009)
   }
 }
 await nav.filter({hasText:'Slide to Confirm'}).click()
 await page.waitForFunction(()=>document.querySelector('video').duration===33.2)
 assert.equal(await samples.count(),6)
 for(const theme of [0,16.6]){
   await page.locator('video').evaluate((v,t)=>v.currentTime=t+.25,theme)
   for(const [i,t] of [1.33,2.82,4.6,9.88,11.88,16.29].entries()){
     await samples.nth(i).click()
     await page.waitForFunction(()=>!document.querySelector('video').seeking)
     assert(Math.abs(await page.locator('video').evaluate(v=>v.currentTime)-(theme+t))<.009)
   }
 }
 await nav.filter({hasText:'Toast'}).click()
 await page.waitForFunction(()=>document.querySelector('video').duration===22.5)
 assert.equal(await samples.count(),6)
 for(const theme of [0,11.25]){
   await page.locator('video').evaluate((v,t)=>v.currentTime=t+.25,theme)
   for(const [i,t] of [1.81,2.95,5.56,6.7,9.31,10.45].entries()){
     await samples.nth(i).click()
     await page.waitForFunction(()=>!document.querySelector('video').seeking)
     assert(Math.abs(await page.locator('video').evaluate(v=>v.currentTime)-(theme+t))<.009)
   }
 }
 await nav.first().click()
 await page.getByRole('button',{name:'边缘拖动与重抓',exact:true}).click()
 await page.waitForFunction(()=>document.querySelector('video').duration===8.6)
 assert.equal(await samples.count(),5)
 for (const b of await nav.all()){
   await b.click()
   for (const theme of ['dark','light']){
     await page.locator('#study [data-theme="'+theme+'"]').click()
     assert.equal(await page.locator('#study tbody tr').count(),5)
     assert(!/NaN|undefined/.test(await page.locator('#study').innerText()))
     const key=await page.locator('h2').textContent()
     const trace=page.locator('#study .trace')
     assert.equal(await trace.isVisible(),['Sweep','Action Button'].includes(key))
     if(key==='Sweep') assert.match(await trace.innerText(),/说明文字共 4 组/)
   }
   await page.locator('#study button',{hasText:'查看对应录像'}).click()
   await page.waitForFunction(()=>document.querySelector('video').readyState>=1,null,{timeout:3000})
   assert(await page.evaluate(()=>{const k=document.querySelector('h2').textContent;return decodeURI(document.querySelector('video').src).endsWith(glassStudy.records[k].clip+' Comparison.mp4')}))
 }
 const evidence=await page.evaluate(()=>window.glassStudy.evidence)
 await nav.first().click()
 const marks=page.locator('#offsets button')
 assert.equal(await marks.count(),evidence.lettering.beyondPixel)
 for(const [i,{clip,ms,frame,dark,web,app,lens}] of evidence.lettering.excursions.entries()){
   const sample=Math.round(ms*.06)
   assert.equal(frame,sample-3+(dark?258:0))
   // A seek request alone cannot establish which frame reached the compositor.
   await page.locator('video').evaluate((v,expected)=>{
     v.presentedTime=null
     v.requestVideoFrameCallback(function presented(_,metadata){
       v.presentedTime=metadata.mediaTime
       if(Math.abs(metadata.mediaTime*60-expected)>=.01)v.requestVideoFrameCallback(presented)
     })
   },frame)
   await marks.nth(i).click()
   await page.waitForFunction(({clip,frame})=>{
     const v=document.querySelector('video')
     return v.paused&&!v.seeking&&v.readyState>=2&&decodeURI(v.currentSrc).endsWith('/'+clip+' Comparison.mp4')&&
       Math.abs(v.currentTime*60-frame-.1)<.02&&Math.abs(v.presentedTime*60-frame)<.01
   },{clip,frame})
   const hint=await page.locator('#hint').innerText()
   if(lens)assert(hint.includes(lens[2].toFixed(2)+' 像素'))
   for(const t of [web,app])assert(hint.includes((t*1000).toFixed(1)+' ms'))
   assert.equal(await page.locator('.tabs [aria-pressed=true]').count(),1)
 }
 await nav.nth(1).click()
 assert(!(await page.locator('#offsets').isVisible()))
 assert.equal(evidence.layout.count,220)
 assert.equal(evidence.play.samples,468)
 assert.equal(evidence.resize.count,672)
 assert.equal(evidence.resize.within,evidence.resize.count)
 assert.equal(evidence.previousResize.count,evidence.resize.count)
 assert.equal(evidence.layout.within+evidence.layout.outliers.length,220)
 assert.equal(await page.locator('#evidence a').count(),3)
 assert.deepEqual(await page.locator('.overview a').evaluateAll(items=>items.map(a=>decodeURIComponent(a.getAttribute('href')))),
   ['Motion Fixes.mp4','Launch.mp4','Component Tour.mp4','LoomGlass.app.zip'])
 assert.equal(sources.size,44)
 assert.equal(await page.locator('#findings button').count(),evidence.layout.outliers.length)
 for(const [i,item] of evidence.layout.outliers.entries()) {
   await page.locator('#findings button').nth(i).click()
   assert.equal(await page.locator('h2').textContent(),item.name)
   assert.equal(await page.locator('#study [aria-pressed=true]').getAttribute('data-theme'),item.theme)
   assert.equal(await page.locator('#study tbody tr').nth(item.index).getAttribute('class'),'outlier')
 }
 const {fileURLToPath}=require('node:url'),fs=require('node:fs')
 const fonts=await page.evaluate(()=>window.glassStudy.fonts)
 for(const [key,name] of Object.entries({geist:'Geist',calSans:'CalSans',geistMono:'GeistMono'})) {
   const bytes=fs.readFileSync('Sources/LoomGlass/Resources/Fonts/'+name+'.ttf')
   assert.equal(fonts[key],require('node:crypto').createHash('sha256').update(bytes).digest('hex'))
 }
 for(const b of await nav.all()){
   await b.click()
   const title=await page.locator('h2').innerText()
   assert.equal(await page.locator('#study a[href*="glass_ui.loom#L"]').count(),1)
   assert.equal(await page.locator('#study a[href*="Gallery/Resources/Examples/"]').count(),1)
   assert.equal(await page.locator('#field-note').isVisible(),['Input','Search','Dialog'].includes(title))
   for (const [key,report] of [['Button','Button%20Icons'],['Button','Button%20Play%20Tracking'],['Badge','Badge%20Alignment'],['Badge','Badge%20Alignment%20Before'],['Carousel','Carousel%20Layers']]) {
     if (title===key) assert.equal(await page.locator(`#study a[href$="${report}.csv"]`).count(),1)
   }
   for (const file of ['Preview%20Resize','Preview%20Resize%20Before']) {
     assert.equal(await page.locator(`#study a[href="${file}.csv"]`).count(),1)
   }
   if(title==='Dialog') {
     assert.equal(await page.locator('#study a[href="Rename%20Focus.mp4"]').count(),1)
     assert.equal(await page.locator('#study a[href="Rename%20Window.mp4"]').count(),1)
     assert.equal(await page.locator('#study a[href="Rename%20Selection.mp4"]').count(),1)
     assert.equal(await page.locator('#study a[href="Rename%20Selection.csv"]').count(),1)
   }
   if(title==='Tabs')assert.equal(await page.locator('#study a[href="Tabs%20Hover.mp4"]').count(),1)
   if(title==='Button'&&await page.evaluate(()=>!!glassStudy.evidence.plus))
     assert.equal(await page.locator('#study a[href="Button%20Plus.csv"]').count(),1)
   if(title==='Action Button') assert.equal(await page.locator('#study a[href="Deployment%20Replay.mp4"]').count(),1)
   if(title==='Action Button'&&await page.evaluate(()=>glassStudy.records['Action Button'].galleryReplay)){
     for(const ext of ['mp4','csv']) assert.equal(await page.locator('#study a[href="Deployment%20Seam.'+ext+'"]').count(),1)
   }
   if(title==='Carousel') assert.equal(await page.locator('#study a[href="Carousel%20Layers%20Before.csv"]').count(),1)
   if(['Button Group','Menu','Dropdown Menu'].includes(title)){
     assert.equal(await page.locator('#study a[href$="glass_menu.loom"]').count(),1)
   }
   if(title==='Action Button'||title==='Sweep'){
     const links=page.locator('#study a')
     for(const name of ['Action%20Bounds.csv','Action%20Input.csv','Action%20Captions.csv','Wave%20Color.csv','Wave%20Phases.csv','GlassWaveBlur.swift']){
       assert.equal(await links.evaluateAll((all,name)=>all.filter(a=>a.href.endsWith(name)).length,name),1)
     }
     if(title==='Sweep') assert.equal(await links.filter({hasText:'金额与说明文字'}).count(),1)
     if(title==='Sweep'&&await page.evaluate(()=>!!glassStudy.records.Sweep.progress)){
       assert.equal(await page.locator('#study a[href="Sweep%20Progress.csv"]').count(),1)
       assert((await page.locator('#study .trace').textContent()).includes('上表保留原始测量'))
     }
   }
   const tour=await page.evaluate(t=>glassStudy.records[t].tour,title)
   for(const theme of ['light','dark']){
     const stamp=tour[theme].settled
     assert(Number.isFinite(stamp))
     await page.locator('#tour button[data-appearance="'+theme+'"]').click()
     await page.waitForFunction(t=>{
       const v=document.querySelector('video')
       return v.src.endsWith('Component%20Tour.mp4')&&v.readyState>=2&&!v.seeking&&v.paused&&Math.abs(v.currentTime-t)<.009
     },stamp)
     assert.equal(await page.locator('#samples a[href="Component%20Tour.csv"]').count(),1)
     assert((await page.locator('#hint').innerText()).includes(title))
   }
   await page.locator('.tabs button').first().click()
   await page.waitForFunction(()=>document.querySelector('video').src.endsWith('%20Comparison.mp4'))
   assert.equal(await page.locator('#tour button[aria-pressed=true]').count(),0)
   for(const href of await page.locator('.overview a,.limits a[href],#evidence a,#study a').evaluateAll(links=>links.map(a=>a.href))){
     if(href.startsWith('file:')) assert(fs.existsSync(fileURLToPath(href)),href)
     else assert(href.startsWith('https://github.com/bilalgursen/liquid-glass/blob/'),href)
   }
 }
 for(const [caption,tab,split,markers] of [
   ['Toast',1,9.5,[.91,2.93,3.85,5.81,6.72,8.81]],
   ['Select',0,8,[.91,1.96,3.1,4.05,5.84,6.68,7.18]],
   ['Popover',0,8,[.91,1.96,3.1,4.05,5.84,6.68,7.18]],
   ['Dropdown Menu',0,9.6,[.95,1.55,4.12,4.99,7.9]],
   ['Carousel',0,17.2,[.58,2.27,4.08,4.45,5.66,7.56,9.11,12.4,15.05]],
   ['Carousel',1,17.2,[.58,2.27,4.08,4.45,5.66,7.56,9.11,12.4,15.05]],
   ['Action Button',0,16.6,[.83,1.68,2.33,2.75,3.5,13.94]],
   ['Sweep',0,8.3,[1.28,1.65,1.8,1.94,2.6,7.4]],
   ['Sweep',1,8.3,[1,1.7,2.18,2.58,3.27,4.28]]
 ]){
   await nav.filter({hasText:caption}).click()
   await page.locator('.tabs button').nth(tab).click()
   await page.waitForFunction(n=>Math.abs(document.querySelector('video').duration-2*n)<.002,split,{timeout:4000})
   assert.equal(await samples.count(),markers.length+1)
   for(const offset of [0,split]){
     for(const [i,t] of markers.entries()){
       await samples.nth(i).click()
       await page.waitForFunction(()=>!document.querySelector('video').seeking)
       assert(Math.abs(await page.locator('video').evaluate(v=>v.currentTime)-offset-t)<.009,caption+' '+offset+' '+t)
     }
     await samples.last().click()
     await page.waitForFunction(()=>!document.querySelector('video').seeking)
   }
 }

 await nav.filter({hasText:'Tabs'}).click()
 await page.waitForFunction(()=>document.querySelector('video').duration===54.4)
 assert.equal(await samples.count(),8)
 for(const [i,[light,dark,local]] of [[0,1,.70],[0,1,2.35],[0,1,2.5833],[0,1,5.06],
       [2,5,.97],[3,6,.83],[4,7,.83]].entries()){
   for(const [marker,segment] of [[i,light],[7,dark],[i,dark],[7,light]]){
     await samples.nth(marker).click()
     await page.waitForFunction(()=>!document.querySelector('video').seeking)
     const time=await page.locator('video').evaluate(v=>v.currentTime)
     assert(Math.abs(time-segment*6.8-local)<.011,'Tabs '+segment+' '+local+' at '+time)
   }
 }
 for(const width of [390,1440]){
   await page.setViewportSize({width,height:900})
   assert(await page.evaluate(()=>document.documentElement.scrollWidth<=window.innerWidth))
 }
 assert.deepEqual(errors,[])
 console.log('Loaded',sources.size,'comparison movies and 44 tour locations for',await nav.count(),'components')
 }finally{await browser.close()}
})()
