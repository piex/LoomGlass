// Inspect the exact React bundles used by the movie recorder, in an isolated browser.
const fs = require('node:fs')
const path = require('node:path')
const {createHash} = require('node:crypto')
const demos = [
  ['Button','button-pull','button',1],
  ['Action Button','action-button-basic','button[data-glass-host]'],
  ['Tabs','tabs-basic','[role=radio]',1],
  ['Badge','badge-basic','[data-glass-host]'],
  // Only the thumb (plus a 10 px margin) accepts a pointer-down.
  ['Slide to Confirm','slide-to-confirm-mirror','[data-glass-slide="thumb"]'],
  ['Card','card-basic','[data-glass-host]'],
  ['Slider','range-slider','canvas',0,'parent'],
  ['Switch','switch','[role=switch]'],
  ['Checkbox','checkbox','[role=checkbox],input[type=checkbox]'],
  ['Select','select-basic','button,[role=combobox]'],
  ['Button Group','button-group-split','[data-glass-host]'],
  ['Dropdown Menu','dropdown-menu-basic','button'],
  ['Popover','popover-basic','button'],
  ['Menu','menu-basic','button'],
  ['Search','search-basic','input'],
  ['Input','input-basic','input'],
  ['Dialog','dialog-basic','button'],
  ['Accordion','accordion-basic','[data-glass-accordion-item]',1],
  ['Toast','toast-basic','button'],
  ['Date Reel','date-reel-basic','[data-reel]'],
  ['Carousel','carousel-vertical','[data-glass-carousel-play]'],
  ['Sweep','sweep-basic','button[data-glass-host]']
]
async function inspect(page, url, [name,slug,selector,index=0,mode], dark, traceSweep = false) {
  await page.goto(url+(dark?'?theme=dark':''))
  await page.evaluate(({dark,slug})=>{
    if(document.documentElement.dataset.theme!==(dark?'dark':'light'))
      throw Error('Regenerate the React pages with the current recorder before inspecting '+slug)
    if(slug==='date-reel-basic'||slug.startsWith('carousel-')) document.querySelector('#root').style.transform='none'
  },{dark,slug})
  let target = page.locator('#root').locator(selector).nth(index)
  if(mode==='parent') target=target.locator('..')
  await target.waitFor({state:'visible',timeout:5000})
  if(slug==='card-basic') await page.locator('[data-bleed]').evaluate(e=>e.style.width='740px')
  await page.evaluate(()=>document.fonts.ready)
  await page.waitForTimeout(slug.startsWith('carousel-')?1850:520)
  async function sample() {
    return target.evaluate(el=>{
      const read=node=>{
        if(!node) return null
        const css=getComputedStyle(node),r=node.getBoundingClientRect()
        const f=n=>Math.round(n*1000)/1000
        const props=['fontSize','fontWeight','lineHeight','paddingInlineStart','paddingInlineEnd','borderRadius',
          'display','gap','alignItems','justifyContent','scale','translate','transform','opacity','filter','backdropFilter',
          'transitionProperty','transitionDuration','transitionTimingFunction','animationName','animationDuration','backgroundColor','color']
        return {tag:node.localName,role:node.getAttribute('role'),label:(node.getAttribute('aria-label')||node.innerText||'').trim().slice(0,55),
          bounds:[r.x+r.width/2,r.y+r.height/2,r.width,r.height].map(f),offset:[node.offsetWidth,node.offsetHeight],
          css:Object.fromEntries(props.map(k=>[k,css[k]]))}
      }
      const host=el.closest('[data-glass-host]')
      const overlay=document.querySelector('[data-glass-toast],[role=dialog],[role=menu],[role=listbox],[role=alertdialog]')
      const timing=window.sweepSample && window.sweepSample()
      return {timing,target:read(el),host:host!==el?read(host):null,overlay:overlay!==el?read(overlay):null,
        child:read(el.querySelector('button,svg,canvas,[role=slider]'))}
    })
  }
  const rest=await sample()
  const [x,y]=rest.target.bounds
  await page.mouse.move(x,y)
  await page.waitForTimeout(300)
  const hover=await sample()
  await page.mouse.down()
  await page.waitForTimeout(200)
  const press=await sample()
  if (name==='Button') await page.mouse.move(x+143,y-35)
  else if (name==='Slider'||name==='Slide to Confirm') await page.mouse.move(x+34,y)
  else if (name==='Date Reel') await page.mouse.move(x,y-44)
  await page.waitForTimeout(340)
  const hold=await sample()
  if(name==='Slide to Confirm' && Math.abs(hold.target.bounds[0]-x-34)>1)
    throw Error('Confirmation thumb did not follow the drag')
  if(traceSweep) await target.evaluate(button=>{
    const timing={release:0,paid:0,paint:0}
    button.addEventListener('click',()=>{timing.release=performance.now()},{once:true,capture:true})
    new MutationObserver(()=>{
      if(button.dataset.state==='success' && !timing.paid) timing.paid=performance.now()
    }).observe(button,{attributes:true,attributeFilter:['data-state']})
    function frame(t) {
      timing.paint=t
      if(!timing.release || t-timing.release<1000) requestAnimationFrame(frame)
    }
    requestAnimationFrame(frame)
    window.sweepSample=()=>{
      const text=button.querySelector('[data-glass-letter]')?.parentElement?.parentElement
      const transition=text?.getAnimations().find(a=>a.transitionProperty==='width')
      return {elapsed:performance.now()-timing.release,paid:timing.paid-timing.release,
              paint:timing.paint-timing.release,widthAge:transition?.currentTime??-1,
              state:button.dataset.state}
    }
  })
  await page.mouse.up()
  await page.waitForTimeout(700)
  const release=await sample()
  return {rest,hover,press,hold,release}
}
module.exports=async function({browser,prepare,folder,revision,stylePath}) {
  const sha=file=>createHash('sha256').update(fs.readFileSync(file)).digest('hex')
  const font=name=>sha('Sources/LoomGlass/Resources/Fonts/'+name+'.ttf')
  const results={revision,css:sha(stylePath),font:font('Geist'),display:font('CalSans'),mono:font('GeistMono'),
    browser:browser.version(),components:{}}
  const output=path.join(folder,'react-styles.json')
  if (process.env.RETRY_MISSING && fs.existsSync(output)) {
    const previous=JSON.parse(fs.readFileSync(output))
    if(['revision','css','font','display','mono','browser'].some(key=>previous[key]!==results[key])) throw Error('Changed reference')
    results.components=previous.components
  }
  const failures=[]
  for(const demo of demos) {
    const [name,slug,selector,index=0]=demo
    if(results.components[name]) continue
    const entry={slug,selector,index}
    try {
      const url=await prepare(slug)
      for(const dark of [false,true]) {
        const page=await browser.newPage({viewport:{width:1440,height:920},deviceScaleFactor:2})
        const errors=[]
        page.setDefaultTimeout(3500)
        page.on('pageerror',err=>errors.push(err.message))
        try {
          entry[dark?'dark':'light']=await inspect(page,url,demo,dark)
          if(errors.length) throw Error(errors.join(','))
        } finally {await page.close()}
      }
      results.components[name]=entry
      console.log(name,entry.light.rest.target.bounds.join(','),entry.light.rest.target.label)
    } catch(err) {
      failures.push(name)
      console.error(name,String(err).slice(0,400))
    }
    fs.writeFileSync(output,JSON.stringify(results,null,2))
  }
  if(failures.length) throw Error('Missing React probes for '+failures.join(', '))
}

// Repeat the real-time probe without replacing the main 22-component
// sample. Chrome can commit the new word on adjacent display frames.
if (require.main === module) {
  const {chromium}=require('playwright-core')
  const {pathToFileURL}=require('node:url')
  const [folder,out,rounds='7']=process.argv.slice(2)
  if(!folder||!out||!Number.isInteger(+rounds)||+rounds<1) throw Error('Usage: node scripts/inspect-react-styles.cjs <reference export> <report dir> [runs per theme]')
  const url=pathToFileURL(path.resolve(folder,'sweep-basic.html')).href
  const original=JSON.parse(fs.readFileSync(path.join(folder,'react-styles.json')))
  const native=JSON.parse(fs.readFileSync(path.join(out,'loom-styles.json'))).Sweep
  const demo=demos.find(d=>d[0]==='Sweep')
  const fmt=x=>Number(x.toFixed(3))
  ;(async()=>{
    const browser=await chromium.launch({headless:true, channel:'chrome'})
    if(browser.version()!==original.browser){
      await browser.close()
      throw Error('The browser version differs from the main capture')
    }
    const rows=['theme,run,click_to_sample_ms,click_to_paid_ms,last_raf_ms,label_width_age_ms,react_width,react_height,loom_width,loom_height,abs_width_delta']
    try {
      for(let i=1;i<=+rounds;i++) for(const theme of ['light','dark']){
        const page=await browser.newPage({viewport:{width:1440,height:920},deviceScaleFactor:2})
        const errors=[]
        page.on('pageerror',e=>errors.push(e.message))
        try {
          const {release}=await inspect(page,url,demo,theme==='dark',true)
          const timing=release.timing
          if(errors.length||timing.state!=='success'||timing.paid<=0) throw Error('Sweep failed to turn green '+errors.join(', '))
          const [, ,w,h]=release.target.bounds
          const [, ,nw,nh]=native[theme].release
          const sample=[theme,i,...[timing.elapsed,timing.paid,timing.paint,timing.widthAge,w,h,nw,nh,Math.abs(w-nw)].map(fmt)]
          rows.push(sample.join(','))
          console.log(sample.join(','))
        } finally { await page.close() }
      }
    } finally { await browser.close() }
    fs.writeFileSync(path.join(out,'Sweep Timing.csv'),rows.join('\n')+'\n')
  })().catch(error=>{console.error(error);process.exitCode=1})
}
