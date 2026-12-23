// Build the upstream demos locally, then record only Chrome's demo window.
const { chromium } = require('playwright-core')
const { build } = require('esbuild')
const { spawn } = require('node:child_process')
const { once } = require('node:events')
const fs = require('node:fs')
const path = require('node:path')
const { pathToFileURL } = require('node:url')

// Chrome can acknowledge mouse moves a full display frame later. Send
// each scheduled point at its deadline, keeping the browser's native event
// timestamps. Acknowledgements never determine the next point's velocity.
function dragQueue(mouse) {
  const moves=[]
  return {
    move(x,y) { moves.push(mouse.move(x,y)) },
    async up() { await Promise.all([...moves.splice(0), mouse.up()]) },
  }
}

const [sourceRoot, stylePath, destination, ...names] = process.argv.slice(2)
const prepareOnly = names[0] === '--prepare'
if (prepareOnly) names.shift()
const inspectStyles = names.length === 1 && names[0] === '--styles'
const inspectLayout = names.length === 1 && names[0] === '--preview-layout'
const menuDemos = ['menu-basic','menu-sides','menu-options','dropdown-menu-basic','dropdown-menu-group','dropdown-menu-stretch']
const popupDemos = [...menuDemos,'popover-basic','select-basic']
const popups = ['popover','select','popover-key','select-key']
const demoSlug = name => popups.includes(name) ? name.replace(/-key$/,'')+'-basic' : name
const modes = ['switch', 'checkbox', 'switch-dark', 'checkbox-dark', 'switch-colors', 'checkbox-colors', 'switch-colors-dark', 'checkbox-colors-dark']
const toasts = ['basic','types','custom','promise'].flatMap(s=>['toast-'+s,'toast-'+s+'-dark'])
const confirmations = ['slide-to-confirm-mirror', 'slide-to-confirm-compact'].flatMap(s => [s,s+'-dark'])
const sliders = ['range-slider','range-slider-dark','range-slider-colors','range-slider-colors-dark']
const buttons = ['clear','props','tinted','link','scrim','corners','pull','scroll','relay','edge'].flatMap(s=>['button-'+s,'button-'+s+'-dark'])
const dialogs = ['basic','stack','inline','alert'].flatMap(s=>['dialog-'+s,'dialog-'+s+'-dark'])
const groups = ['button-group-basic','button-group-split','button-group-vertical'].flatMap(s=>[s,s+'-dark'])
const reels = ['date-reel-basic','date-reel-basic-dark']
const surfaces = ['badge-basic','badge-colors','badge-palette','badge-product','badge-dock','badge-tint','badge-inline','card-basic','card-widgets'].flatMap(s=>[s,s+'-dark'])
const accordions = ["accordion-basic","accordion-tiles"].flatMap(s => [s,s+"-dark"])
const actions = ['action-button-pull','sweep-pull','action-button-basic','action-button-reset','sweep-basic','sweep-options'].flatMap(s => [s,s+'-dark'])
const fields = ['input-basic','input-basic-dark','search-basic','search-basic-dark','search-flow','search-flow-dark']
const carousels = ['carousel-vertical','carousel-basic'].flatMap(s=>[s,s+'-dark'])
const tabs = ['tabs-basic', 'tabs-icons', 'tabs-vertical', 'tabs-hold'].flatMap(x => [x, x + '-dark'])
if (!destination || !inspectStyles && !inspectLayout && names.some(name => !popupDemos.includes(demoSlug(name.replace(/-dark$/,''))) && !toasts.includes(name) && !dialogs.includes(name) && !buttons.includes(name) && !groups.includes(name) && !reels.includes(name) && !surfaces.includes(name) && !accordions.includes(name) && !actions.includes(name) && !fields.includes(name) && !modes.includes(name) && !tabs.includes(name) && !sliders.includes(name) && !confirmations.includes(name) && !carousels.includes(name))) {
  console.error('Usage: node scripts/record-controls-reference.cjs <reference-root> <site.css> <output-folder> [demos...]')
  process.exit(1)
}
const folder = path.resolve(destination)
const root = path.resolve(sourceRoot)
const revision = require('./check-upstream.cjs')(root)
const url = file => pathToFileURL(path.resolve(file)).href
const font = name => url('Sources/LoomGlass/Resources/Fonts/' + name + '.ttf')
const css = url(stylePath)
fs.mkdirSync(folder, { recursive: true })

async function prepare(slug) {
  slug = demoSlug(slug)
  if (slug === 'search-flow') slug = 'search-basic'
  if (slug === 'toast-promise') slug = 'toast-types'
  const component = buttons.includes(slug) || dialogs.includes(slug) || toasts.includes(slug) ? 'glass-button' : groups.includes(slug) ? 'glass-button-group' : slug.startsWith('badge-') ? 'glass-badge' : slug.startsWith('card-') ? 'glass-card' : slug === 'sweep-options' ? 'sweep-options' : actions.includes(slug) ? 'glass-action-button' : slug.startsWith('tabs-') ? 'glass-tabs' : confirmations.includes(slug) ? 'glass-slide-to-confirm' : null
  const demo = './src/docs/demos/' + (reels.includes(slug) || accordions.includes(slug) || component || fields.includes(slug) || carousels.includes(slug) || popupDemos.includes(slug) ? 'glass-' : '') + slug + '.tsx'
  await build({
    stdin: {
      contents: "import {createRoot} from 'react-dom/client';import Demo from '" + demo +
        "';createRoot(document.getElementById('root')).render(<Demo/>)",
      resolveDir: root, loader: 'tsx'
    },
    // Resolve only the requested export of the entry point in an isolated demo.
    plugins: component ? [{name:'demo', setup(builder) {
      if (component === 'sweep-options') {
        builder.onResolve({filter:/^@\/components\/liquid-glass$/}, () => ({path:'options',namespace:'options'}))
        builder.onLoad({filter:/.*/,namespace:'options'}, () => ({
          contents:"export {GlassButton} from './glass-button';export {GlassTabs} from './glass-tabs'",
          resolveDir:path.join(root,'src/components/liquid-glass')
        }))
        return
      }
      builder.onResolve({filter:/^@\/components\/liquid-glass$/}, () => ({
        path:path.join(root, 'src/components/liquid-glass/' + component + '.tsx')
      }))
    }}] : [],
    absWorkingDir: root, alias: { '@': path.join(root, 'src') },
    nodePaths: (process.env.NODE_PATH || '').split(path.delimiter).filter(Boolean),
    jsx: 'automatic', bundle: true, define: { 'process.env.NODE_ENV': '"production"' },
    outfile: path.join(folder, slug + '.js')
  })
  const html = path.join(folder, slug + '.html')
  // GlassLens reads and retains the selected label colour on its first measure.
  // Setting the theme after navigation can leave light ink on a dark canvas.
  fs.writeFileSync(html, `<html lang="en" data-theme="light"><head><meta charset="utf-8"><meta name="google" content="notranslate">
    <script>
    if (new URLSearchParams(location.search).get('theme') === 'dark') {
      document.documentElement.dataset.theme = 'dark'
      document.documentElement.classList.add('dark')
    }
    </script>
    <link href="${css}" rel="stylesheet"><style>
    @font-face{font-family:Geist;src:url("${font('Geist')}");font-weight:100 900}
    @font-face{font-family:"Cal Sans";src:url("${font('CalSans')}");font-weight:400}
    @font-face{font-family:"Geist Mono";src:url("${font('GeistMono')}");font-weight:400}
    body{font-family:var(--font-sans)}body,#root{height:100vh;margin:0}
    #root{display:flex;align-items:center;justify-content:center;background:var(--stage)}
    ${carousels.includes(slug) ? '#root{margin:auto;width:740px;transform:translateY(120vh)}body{overflow:hidden}' : ''}
    ${reels.includes(slug) ? '#root{transform:translateY(120vh)}body{overflow:hidden}' : ''}
    </style></head><body><div id="root"></div><script src="${slug}.js"></script></body></html>`)
  return url(html)
}

async function travel(page, controls, boxes, vertical, until, holdOnly) {
  const last = boxes.length - 1
  const mouse = page.mouse
  const state = () => controls.evaluateAll(els => els.findIndex(el => el.getAttribute('aria-checked') === 'true'))
  async function press(index, time, hold, expected, action) {
    const a = boxes[index]
    await until(time - 45)
    await mouse.move(a.x, a.y)
    await until(time)
    const drag = dragQueue(mouse)
    await mouse.down()
    if (action === 'cancel') {
      await until(time + 330)
      drag.move(a.x + (vertical ? 85 : 0), a.y + (vertical ? 0 : 60))
    } else if (action === 'drag') {
      for (const [t0, from, to] of [[100, last, 0],[500, 0, 1]]) {
        for (let i=1; i<=18; i++) {
          await until(time + t0 + i*20)
          const f = i/18
          drag.move(boxes[from].x*(1-f)+boxes[to].x*f, boxes[from].y*(1-f)+boxes[to].y*f)
        }
      }
    }
    await until(time+hold)
    await drag.up()
    await until(time+hold+110)
    const actual = await state()
    console.log(time, index, '=>', actual)
    if (actual !== expected) throw Error('Unexpected selection at ' + time)
  }
  if (holdOnly) {
    await press(last,650,460,1,'cancel')
    await press(0,2200,520,0)
    await press(last,4250,960,1,'drag')
    return
  }
  await press(last,650,75,last)
  await press(0,940,75,0)
  await press(last,2150,460,0,'cancel')
  await press(last,3350,420,last)
  await press(last,4670,960,1,'drag')
}

async function scrub(page, boxes, colors, until) {
  const actions = require('./slider-gestures.json')[colors ? 'colors' : 'brightness']
  for (const {row, start, hold, at, moves, expected} of actions) {
    const r = boxes[row]
    const x = r.x + (at/100 - 0.5)*r.width
    await until(start-45)
    await page.mouse.move(x, r.y)
    await until(start)
    const drag = dragQueue(page.mouse)
    await page.mouse.down()
    let last = 0, dx = 0
    for (const [delay, end] of moves) {
      const steps = Math.max(1, Math.ceil(Math.abs(end-dx)/12))
      for (let j=1; j<=steps; j++) {
        await until(start + last + Math.round((delay-last)*j/steps))
        drag.move(x + dx + (end-dx)*j/steps, r.y)
      }
      last = delay
      dx = end
    }
    await until(start+hold)
    await drag.up()
    await until(start+hold+150)
    const actual = await page.locator('input[type=range]').nth(row).inputValue({timeout:1500})
    console.log(start, actual)
    if (Number(actual) !== expected) throw Error('Expected ' + expected + ' at ' + start + ', got ' + actual)
  }
}

async function confirmSlide(page, control, compact, until) {
  await page.evaluate(()=>{
    window.confirmInput=[]
    for (const type of ['pointerdown','pointermove','pointerup']) document.addEventListener(type,event=>{
      if (event.buttons || type==='pointerup') window.confirmInput.push([event.timeStamp,type,event.clientX,event.clientY])
    },true)
  })
  const slide = control.locator('[data-glass-slide=thumb]')
  const travel = compact ? 160 : 192
  for (const {start, moves, lift} of require('./confirm-gestures.json')) {
    await until(start-55)
    const r = await slide.boundingBox()
    const x = r.x+r.width/2, y = r.y+r.height/2
    await page.mouse.move(x,y)
    await until(start)
    const drag = dragQueue(page.mouse)
    await page.mouse.down()
    let last = 0, dx = 0
    for (const [delay, fraction] of moves) {
      const steps = dx === fraction ? 1 : Math.round((delay-last)/20)
      for (let j=1; j<=steps; j++) {
        await until(start + last + Math.round((delay-last)*j/steps))
        drag.move(x + travel*(dx + (fraction-dx)*j/steps),y)
      }
      last = delay
      dx = fraction
    }
    await until(start+lift)
    await drag.up()
  }
  const states = [[3470,compact ? 'pending' : 'success'],[4700,'success'],[7970,'idle']]
  for (const [ms,expected] of states) {
    await until(ms)
    const actual = await control.getAttribute('data-state')
    const progress = Number(await control.getAttribute('aria-valuenow'))
    console.log(ms, actual, progress)
    if (actual !== expected || progress !== (expected === 'idle' ? 0 : 100)) throw Error('Unexpected state at ' + ms)
  }
}

async function record(browser, mode) {
  const dark = mode.endsWith('-dark')
  const slug = mode.replace('-dark','')
  const isSwitch = slug.startsWith('switch')
  const colors = slug.endsWith('colors')
  const title = 'GlassControls' + process.pid + mode
  const base = path.join(folder, 'retina-' + mode)
  if (fs.existsSync(base + '.mp4')) throw Error('Recording already exists at ' + base)
  const page = await browser.newPage({ viewport: {width:1440, height:920}, deviceScaleFactor:2 })
  if (['date-reel-basic','slide-to-confirm-mirror','card-basic','badge-basic'].includes(slug)) {
    // Freeze Date only. Keep timers, performance.now() and rAF on the capture clock.
    const {year,month,day,hour,minute} = require('./recording-calendar.json')
    await page.clock.setFixedTime(new Date(year,month-1,day,hour,minute))
  }
  // A new tab can inherit the previous window's pointer at its centre.
  // Keep the badge's offset parent cold until the scheduled first hover.
  if (slug.startsWith('badge-')) await page.mouse.move(245,265)
  const demo = await prepare(['button-scroll','button-relay','button-edge'].includes(slug) ? 'button-pull' : slug === 'tabs-hold' ? 'tabs-basic' : actions.includes(mode) ? slug.replace('-pull','-basic') : slug)
  await page.goto(demo + (dark ? '?theme=dark' : ''))
  await page.evaluate(([title, dark]) => {
    document.title = title
    if (document.documentElement.dataset.theme !== (dark ? 'dark' : 'light'))
      throw Error('Unexpected initial theme for ' + title)
  }, [title, dark])
  if(popups.includes(slug) || ['popover-basic','select-basic'].includes(slug))
    return require('./record-popup-reference.cjs')(page,mode,title,base)
  if(menuDemos.includes(slug)) return require('./record-menu-reference.cjs')(page,mode,title,base)
  if(carousels.includes(mode)) return require('./record-carousel-reference.cjs')(page,mode,title,base)
  const tab = tabs.includes(mode)
  const slider = sliders.includes(mode)
  const confirmation = confirmations.includes(mode)
  const field = fields.includes(mode)
  const action = actions.includes(mode)
  const options = slug === 'sweep-options'
  const accordion = accordions.includes(mode)
  const surface = surfaces.includes(mode)
  const badge = slug.startsWith('badge-')
  if (badge) await page.mouse.move(245,265)
  if (['card-widgets','button-scrim','button-corners','button-group-basic','button-group-split'].includes(slug)) {
    await page.evaluate(()=>{
      const root=document.getElementById('root')
      Object.assign(document.body.style,{display:'grid',placeItems:'center',background:'var(--background)'})
      Object.assign(root.style,{minHeight:'340px',width:'740px',height:'auto',padding:'48px'})
    })
  }
  if (slug === 'card-basic') await page.locator('[data-bleed]').evaluate(e=>{ e.style.width='740px' })
  const reel = reels.includes(mode)
  const dialog = dialogs.includes(mode)
  const button = buttons.includes(mode)
  if (button) await page.evaluate(()=>document.addEventListener('click', e=>e.preventDefault()))
  const group = groups.includes(mode)
  const groupDuration = slug.endsWith('split') ? '7.3' : slug.endsWith('vertical') ? '8.4' : '10.9'
  if (slug === 'button-scroll') await page.evaluate(() => {
    document.body.style.height = '200vh'
    document.documentElement.style.scrollBehavior = 'auto'
  })
  const controls = toasts.includes(mode) ? page.locator('#root button').first() : dialog ? page.locator('#root button').first() : button ? page.locator('#root button,#root a') : group ? page.locator('#root button') : reel ? page.locator('[data-reel],button[data-glass-host]') : surface ? page.locator('[data-glass-host]') : accordion ? page.locator('[data-glass-accordion-item]') : options ? page.getByRole('button', {name:/^Play/}) : action ? page.locator('button[data-glass-host]') : field ? page.locator('input,button[type=submit]') : confirmation ? page.locator('[role=slider]') : slider ? page.locator('canvas').locator('..') : tab ? page.locator('[role=radio]') : page.getByRole(isSwitch ? 'switch' : 'checkbox')
  await controls.first().waitFor({timeout:5000})
  await page.evaluate(() => document.fonts.ready)
  await page.waitForTimeout(500)
  const boxes = await controls.evaluateAll((nodes, labelled) => nodes.map(el => {
    const r = el.getBoundingClientRect()
    if (!labelled) return { x:r.x+r.width/2,y:r.y+r.height/2,width:r.width,height:r.height,text:el.innerText }
    const label = el.parentElement.querySelector('label')
    const b = label.getBoundingClientRect()
    return { x:r.x+r.width/2, y:r.y+r.height/2, width:r.width, height:r.height,
      lx:b.x, ly:b.y, lw:b.width, lh:b.height, stage:getComputedStyle(el).getPropertyValue('--glass-surface'),
      text:label.innerText }
  }), modes.includes(mode))
  if (reel) for (const box of boxes) { box.y -= 920 * 1.2; delete box.text }
  fs.writeFileSync(base + '.json', JSON.stringify(boxes))
  if (options) {
    const geometry = await page.locator('button,input,code,p,[role=radio]').evaluateAll(els=>els.map(el=>{
      const r=el.getBoundingClientRect()
      return [el.innerText || el.value,r.x+r.width/2,r.y+r.height/2,r.width,r.height]
    }))
    fs.writeFileSync(base+'-layout.json', JSON.stringify(geometry))
  }
  if (surface) {
    const layout = await page.locator('#root>div,#root>ul,#root>nav,[data-glass-host],p,li,[data-glass-host] svg').evaluateAll(nodes => nodes.map(el=>{
      const b=el.getBoundingClientRect(), s=getComputedStyle(el)
      const parent=el.offsetParent?.getBoundingClientRect()
      return {label:el.innerText?.slice(0,35),type:el.tagName,glass:el.hasAttribute('data-glass-host'),
        box:[b.x,b.y,b.width,b.height],parent:parent && [parent.x,parent.y,parent.width,parent.height],font:s.font,color:s.color}
    }))
    fs.writeFileSync(base+'-layout.json',JSON.stringify(layout))
  }
  const duration = slug.endsWith('-basic') ? '7.4' : slug === 'card-widgets' ? '1.8' : '3.8'
  const child = spawn('.build/record-window', [title, base + '.mp4', slug === 'toast-promise' ? '9.8' : toasts.includes(mode) ? '3.9' : dialog ? '4.8' : button ? '4.6' : group ? groupDuration : reel ? '15.9' : surface ? duration : field || action || accordion ? '8.5' : confirmation ? '8.5' : tab ? '7.0' : slider && !colors ? '6.2' : isSwitch && !colors ? '6' : '4.5'])
  child.stderr.pipe(process.stderr)
  const done = once(child, 'exit')
  const ready = await Promise.race([once(child.stdout,'data'), done])
  if (!String(ready[0]).includes('READY')) throw Error('Capture failed: ' + ready[0])
  const start = performance.now()
  const until = ms => page.waitForTimeout(Math.max(0, ms - performance.now() + start))
  async function press(i, time, hold, expected, dx = 0, moves = [], label = false) {
    const r = boxes[i]
    const x = label ? r.lx + 15 : r.x + dx
    await until(time-45)
    await page.mouse.move(x,r.y)
    await until(time)
    const drag = dragQueue(page.mouse)
    await page.mouse.down()
    for (const [delay, delta] of moves) {
      await until(time+delay)
      drag.move(x+delta,r.y)
    }
    await until(time+hold)
    await drag.up()
    await until(time+hold+250)
    const actual = await controls.nth(i).getAttribute('aria-checked')
    if (actual !== String(expected)) throw Error(mode + ' unexpected state at ' + time + ' ms: ' + actual)
  }
  if (slug === 'toast-promise') {
    const button = page.getByRole('button',{name:'Promise',exact:true})
    const retry = page.getByRole('button',{name:'Retry',exact:true})
    await page.evaluate(() => {
      window.toastTrace=[]
      const start=performance.now()
      const sample=()=>{
        const cards=[...document.querySelectorAll('[data-glass-toast]')].filter(node=>node.getBoundingClientRect().width>0)
        const seen=cards.map(node=>{
          const r=node.getBoundingClientRect()
          return [r.x+r.width/2,r.y+r.height/2,r.width,r.height,node.textContent]
        })
        window.toastTrace.push([performance.now()-start,seen])
        requestAnimationFrame(sample)
      }
      sample()
    })
    const click=async(target,at)=>{
      await until(at-105)
      const q=await target.boundingBox()
      if(!q) throw Error('Missing toast control at '+at)
      await page.mouse.move(q.x+q.width/2,q.y+q.height/2)
      await until(at-48)
      await page.mouse.down()
      await until(at)
      await page.mouse.up()
      await page.mouse.move(720,230)
    }
    await click(button,750)
    await until(3160)
    if (!await page.getByText('Photos uploaded',{exact:true}).first().isVisible()) throw Error('First upload did not complete')
    await click(button,3600)
    await until(6100)
    if (!await retry.isVisible()) throw Error('Second upload did not offer retry')
    await click(retry,6600)
    await until(9370)
    if (!await page.getByText('Photos uploaded',{exact:true}).first().isVisible() || await retry.isVisible()) throw Error('Retry did not complete')
    fs.writeFileSync(base+'-trace.json',JSON.stringify(await page.evaluate(()=>window.toastTrace)))
  } else if (toasts.includes(mode)) {
    const example = slug.slice(6)
    const trigger = example === 'types' ? page.getByRole('button',{name:'Info',exact:true}) : controls
    await page.evaluate(() => {
      window.toastTrace = []
      const start = performance.now()
      function sample(){
        const card = document.querySelector('[data-glass-toast]')
        const r = card?.getBoundingClientRect()
        window.toastTrace.push([performance.now()-start, r ? [r.x+r.width/2,r.y+r.height/2,r.width,r.height] : null])
        requestAnimationFrame(sample)
      }
      sample()
    })
    await until(350)
    await trigger.click()
    const panel = page.locator('[data-glass-toast]').first()
    await panel.waitFor({timeout:1800})
    await until(1310)
    const {x,y,width,height} = await panel.boundingBox()
    const cx = x+10, cy = y+height/2
    for (const [ms,dx,dy] of require('./toast-gestures.json')[example]){
      await until(ms-80)
      await page.mouse.move(cx,cy)
      await until(ms)
      const drag = dragQueue(page.mouse)
      await page.mouse.down()
      for(let j=1;j<=12;j++){
        await until(ms+20*j)
        drag.move(cx+dx*j/12,cy+dy*j/12)
      }
      await until(ms+480)
      await drag.up()
    }
    await until(3660)
    if (await panel.count()) throw Error('Toast did not dismiss '+mode)
    fs.writeFileSync(base+'-trace.json', JSON.stringify(await page.evaluate(()=>window.toastTrace)))
  } else if (dialog) {
    const panel = page.locator('[role=dialog],[role=alertdialog],dialog').filter({visible:true}).last()
    await until(400)
    await page.mouse.move(boxes[0].x,boxes[0].y)
    await until(600)
    await page.mouse.down()
    await until(740)
    await page.mouse.up()
    await until(1500)
    const actions = page.locator('[data-glass-pick]')
    const sample = () => actions.evaluateAll(nodes=>nodes.map(node=>{
      const r=node.getBoundingClientRect(), c=getComputedStyle(node)
      return {title:node.innerText,x:r.x+r.width/2,y:r.y+r.height/2,width:r.width,height:r.height,
              color:c.backgroundColor,scale:c.scale,ease:c.transitionTimingFunction}
    }))
    const rest = await sample()
    const main = rest.at(-1)
    if (!main || !await panel.count()) throw Error('Dialog did not appear '+mode)
    const pane = await panel.boundingBox()
    const cancel = rest.find(item=>item.title==='Cancel' || item.title==='Not Now')
    const action = slug==='dialog-stack' ? rest.find(a=>a.title==='Don’t Save') : main
    const results = {pane,rest}
    await until(1690)
    await page.mouse.move(cancel.x,cancel.y)
    await until(1960)
    await page.mouse.down()
    await until(2035)
    results.mid = await sample()
    await until(2260)
    results.pressed = await sample()
    await until(2320)
    await page.mouse.move(pane.x+32,pane.y+34)
    await until(2460)
    await page.mouse.up()
    await until(2820)
    results.returned = await sample()
    if (results.returned.length!==rest.length) throw Error('Unexpected dismissal '+mode)
    if (slug==='dialog-alert') await page.getByRole('checkbox').click()
    await until(3080)
    await page.mouse.move(action.x,action.y)
    await until(3380)
    await page.mouse.down()
    await until(3710)
    results.final = await sample()
    await until(3760)
    await page.mouse.up()
    await until(4270)
    if (await panel.count()) throw Error('Dialog still open '+mode)
    results.result = await controls.innerText()
    console.log(mode, JSON.stringify(results))
    fs.writeFileSync(base+'-pane.json',JSON.stringify(results))
  } else if (button) {
    const samples = []
    const trace = ['button-pull','button-scrim','button-edge'].includes(slug)
    if (trace) await controls.evaluateAll(nodes => {
      const origin = performance.now()
      const frames = [], events = []
      window.buttonTrace = {frames,events}
      const sample = () => {
        const time = performance.now() - origin
        frames.push([time,...nodes.map(el => {
          const r = el.getBoundingClientRect()
          return [r.x+r.width/2,r.y+r.height/2,r.width,r.height]
        })])
        if (time < 4400) requestAnimationFrame(sample)
      }
      sample()
      for (const type of ['pointermove','pointerdown','pointerup']) {
        addEventListener(type, e => events.push([performance.now()-origin, type, e.clientX, e.clientY]), true)
      }
    })
    const drag = dragQueue(page.mouse)
    let pressed=false
    for (const [ms, action, index, dx=0, dy=0] of require('./button-gestures.json')[slug.slice(7)]) {
      await until(ms)
      if (action === 'scroll') await page.evaluate(y => window.scrollTo(0, y), index)
      else if (action === 'sample') {
        const b = await controls.nth(index).boundingBox()
        const offset = await page.evaluate(() => window.scrollY)
        if (offset !== dx) throw Error('Unexpected scroll displacement '+offset)
        samples.push({ms, index, offset, x:b.x+b.width/2-boxes[index].x, pull:b.y+b.height/2+offset-boxes[index].y, height:b.height})
      }
      else if (action === 'down') { await page.mouse.down(); pressed=true }
      else if (action === 'up') { await drag.up(); pressed=false }
      else if (action === 'out') await page.mouse.move(325,350)
      else if (pressed) drag.move(boxes[index].x+dx,boxes[index].y+dy)
      else await page.mouse.move(boxes[index].x+dx,boxes[index].y+dy)
    }
    if (trace) {
      await until(4440)
      fs.writeFileSync(base+'-bounds.json',JSON.stringify(await page.evaluate(()=>window.buttonTrace)))
    }
    if (samples.length) fs.writeFileSync(base+(slug==='button-relay' ? '-relay.json' : '-scroll.json'),JSON.stringify(samples))
  } else if (group) {
    const example = slug.split('-').at(-1)
    await page.evaluate(() => {
      const start = performance.now()
      const hosts = [...document.querySelectorAll('[data-glass-host]')]
      window.groups = []
      window.groupEvents = []
      for(const [i,host] of hosts.entries()) {
        for(const type of ['pointerenter','pointerleave','pointerdown','pointerup','pointercancel']){
          host.addEventListener(type,e=>window.groupEvents.push([performance.now()-start,i,type,e.clientX,e.clientY]))
        }
      }
      const tick = () => {
        const now = performance.now()-start
        const menu = document.querySelector('[role=menu]')
        const boxes = [...hosts,menu].map(el=>{
          if (!el) return null
          const r = el.getBoundingClientRect()
          return [r.x+r.width/2,r.y+r.height/2,r.width,r.height]
        })
        window.groups.push([now, boxes,document.querySelector('#root').textContent.match(/Zoom (\d)/)?.[1]||''])
        if (now < 11000) requestAnimationFrame(tick)
      }
      requestAnimationFrame(tick)
    })
    for (const [ms,action,i] of require('./group-gestures.json')[example]) {
      await until(ms)
      if (action==='point') await page.mouse.move(boxes[i].x,boxes[i].y)
      if (action==='out') await page.mouse.move(390,350)
      if (action==='down') await page.mouse.down()
      if (action==='up') await page.mouse.up()
      if (action==='menu') {
        const r=await page.getByRole('menuitem').nth(i).boundingBox({timeout:500})
        await page.mouse.move(r.x+r.width/2,r.y+r.height/2)
      }
    }
    await until(+groupDuration*1000-280)
    const log = await page.evaluate(()=>window.groups)
    fs.writeFileSync(base+'-events.json',JSON.stringify(await page.evaluate(()=>window.groupEvents)))
    fs.writeFileSync(base+'-trace.json',JSON.stringify(log))
    if (example==='vertical' && [...new Set(log.map(r=>r[2]))].sort().join('')!=='12345') throw Error('Missing map zoom levels')
    if (example==='basic' && (!log.some(r=>r[1].at(-1)) || log.at(-1)[1].at(-1))) throw Error('Menu failed to open or close')
  } else if (reel) {
    if (boxes.length !== 9) throw Error('Expected six wheels and three presets')
    await until(300)
    await page.evaluate(() => {
      const root = document.querySelector('#root')
      const start = performance.now()
      const cols = Array.from(document.querySelectorAll('[data-reel]'))
      window.trace = []
      window.pointerTrace = []
      for (const kind of ['pointerdown','pointermove','pointerup']) {
        document.addEventListener(kind,e=>{
          if (e.buttons || kind==='pointerup') window.pointerTrace.push([performance.now()-start,kind,e.clientX,e.clientY])
        },true)
      }
      const tick = () => {
        const now = performance.now()-start
        const values = cols.map(col=>{
          const band = col.querySelector('[data-reel-window]')
          const nearest = [...band.children].map(el=>{
            const m = el.style.transform.match(/translate3d[(]0px, ([-.0-9]+)px/)
            return [el.textContent, m ? Number(m[1]) : Infinity]
          }).sort((a,b)=>Math.abs(a[1])-Math.abs(b[1]))[0]
          return [...nearest,+getComputedStyle(band).opacity]
        })
        window.trace.push([now,values,document.querySelector('p[aria-live]').textContent])
        if (now<15200) requestAnimationFrame(tick)
      }
      root.style.transform='none'
      requestAnimationFrame(tick)
    })
    for (const [ms,index,offset,hold,moves] of require('./reel-gestures.json')) {
      const {x,y} = boxes[index]
      await until(ms-85)
      await page.mouse.move(x,y+offset)
      await until(ms)
      const drag = dragQueue(page.mouse)
      await page.mouse.down()
      for (const [delay,dy] of moves) {
        await until(ms+delay)
        drag.move(x,y+offset+dy)
      }
      await until(ms+hold)
      await drag.up()
      await until(ms+hold+100)
      await page.mouse.move(390,265)
    }
    await until(15540)
    const trace = await page.evaluate(()=>window.trace)
    fs.writeFileSync(base+'-trace.json', JSON.stringify(trace))
    fs.writeFileSync(base+'-pointer.json', JSON.stringify(await page.evaluate(()=>window.pointerTrace)))
    console.log(trace.length,trace.at(-1))
  } else if (surface) {
    if (badge) {
      const parent = await controls.first().evaluate(el => {
        const parent=el.offsetParent
        window.badgeEvents=[]
        for (const type of ['pointerenter','pointerleave']) parent.addEventListener(type,e=>{
          window.badgeEvents.push([performance.now(),type,e.pointerType])
        })
        const p=parent.getBoundingClientRect()
        return {x:p.x+p.width/2,y:p.y+p.height/2}
      })
      await page.mouse.move(245,265)
      for (const [ms, hover] of slug==='badge-basic' ? [[850,true],[2750,false],[3870,true],[4880,false]] : [[650,true],[2140,false]]) {
        await until(ms)
        await page.mouse.move(hover ? parent.x : 245, hover ? parent.y : 265)
      }
      const events = await page.evaluate(()=>window.badgeEvents)
      fs.writeFileSync(base+'-hover.json',JSON.stringify(events))
      console.log(mode,events)
      const expected=slug==='badge-basic' ? 4 : 2
      if (events.length!==expected || events.some(([,type,kind],i)=>kind!=='mouse' ||
          type!==(i%2?'pointerleave':'pointerenter'))) {
        await done
        throw Error(mode+' hover failed')
      }
    } else if (slug === 'card-basic') {
      const samples=[]
      for(const ms of [80,1050,2100,3100,4100,5100,6100,7050]) {
        await until(ms)
        const rows=await page.locator('[data-glass-marquee]').evaluateAll(els=>els.map(el=>{
          const b=el.getBoundingClientRect()
          return [b.x,b.y,b.width,el.getAnimations()[0]?.currentTime]
        }))
        samples.push({ms:performance.now()-start,rows})
      }
      fs.writeFileSync(base+'-rows.json',JSON.stringify(samples))
    }
  } else if (accordion) {
    const tiles = slug === 'accordion-tiles'
    const keys = tiles ? ['hours','excused','fitr','zakat'] : ['shahada','salah','zakat','sawm','hajj']
    const steps = {prev:'Previous pillar',next:'Next pillar',close:'Close'}
    const states = []
    try {
      for (const [ms, key, expected] of require('./accordion-gestures.json')[tiles ? 'tiles' : 'basic']) {
        await until(ms - 60)
        const target = steps[key] ? page.getByRole('button',{name:steps[key],exact:true}) :
          controls.nth(keys.indexOf(key)).locator('button').first()
        const b = await target.boundingBox({timeout:1200})
        const x = b.x + b.width/2, y = b.y + b.height/2
        await page.mouse.move(x,y)
        await until(ms)
        await page.mouse.down()
        await until(ms+100)
        await page.mouse.up()
        await until(ms+165)
        const index = await controls.evaluateAll(items => items.findIndex(el=>el.hasAttribute('data-open')))
        states.push({ms,key,index,x,y,w:b.width,h:b.height})
        if (index !== expected) throw Error(mode+' unexpected selection: '+JSON.stringify(states))
        await page.mouse.move(390,320)
        if (key === 'shahada' || key === 'excused' && ms < 1000) {
          await until(ms+770)
          const layout = await page.locator('[data-glass-accordion-item], [data-glass-accordion-control], [data-glass-accordion-panel], [data-glass-accordion-panel] p').evaluateAll(els=>els.map(el=>{
            const r = el.getBoundingClientRect(), css = getComputedStyle(el)
            return [el.tagName,el.innerText,r.x,r.y,r.width,r.height,css.font,css.borderRadius]
          }))
          fs.writeFileSync(base+'-layout.json',JSON.stringify(layout))
        }
      }
    } catch (err) { await done; throw err }
    fs.writeFileSync(base+'-states.json', JSON.stringify(states))
  } else if (slug.endsWith('-pull') && action) {
    const host = controls.first()
    const center = boxes[0]
    await host.evaluate((el, elapsed) => {
      const origin = performance.now() - elapsed
      window.pullTrace = []
      function sample() {
        const r = el.getBoundingClientRect()
        const t = performance.now() - origin
        window.pullTrace.push([t, r.x+r.width/2, r.y+r.height/2, r.width, r.height, el.dataset.state])
        if (t < 8350) requestAnimationFrame(sample)
      }
      sample()
    },performance.now()-start)
    const drag = dragQueue(page.mouse)
    let pressed = false
    for (const [ms,type,dx,dy] of require('./action-pull.json')) {
      await until(ms)
      if (type === 'move' && pressed) drag.move(center.x+dx,center.y+dy)
      else if (type === 'move') await page.mouse.move(center.x+dx,center.y+dy)
      else if (type === 'down') { await page.mouse.down(); pressed=true }
      else { await drag.up(); pressed=false }
    }
    const trace = await page.evaluate(()=>window.pullTrace)
    fs.writeFileSync(base+'-trace.json',JSON.stringify(trace))
    if (trace.some(r => r[5] !== 'idle')) throw Error('Unexpected activation on drag outside')
  } else if (action) {
    const states = []
    // Keep the real application clock alongside the encoded video PTS.
    await controls.first().evaluate((button,elapsed)=>{
      const epoch=performance.now()-elapsed
      window.waveTrace=[]
      // Keep hardware delivery, DOM commit and requestAnimationFrame sampling
      // on the same page clock. Each can be a different frame.
      window.actionInput=[]
      for (const type of ['pointerdown','pointerup','click']) {
        button.addEventListener(type,e=>window.actionInput.push({type,ms:performance.now()-epoch,
          eventMS:e.timeStamp-epoch}),true)
      }
      new MutationObserver(()=>{
        window.actionInput.push({type:button.dataset.state,ms:performance.now()-epoch})
      }).observe(button,{attributes:true,attributeFilter:['data-state']})
      const tick=()=>{
        const t=performance.now()-epoch
        const r=button.getBoundingClientRect()
        const root=document.documentElement
        // Use the flex item's text span. An individual glyph can be
        // blurred or translated while the trailing slot is changing.
        const label=button.querySelector('[data-glass-letter]')?.parentElement?.getBoundingClientRect()
        const type=label ? {labelLeft:(label.x-r.x)*48/r.height,labelY:label.y+label.height/2-r.y-r.height/2,
                            labelWidth:label.width*48/r.height} : {}
        window.waveTrace.push({ms:t,state:button.dataset.state,active:root.hasAttribute('data-sweep'),...type,
          x:r.x+r.width/2,y:r.y+r.height/2,w:r.width,h:r.height,
          page2:document.querySelector('p')?.innerText?.includes('Page two')||false,
          visible:[...document.querySelectorAll('canvas')].filter(c=>c.offsetWidth>=1200&&c.offsetHeight>=800&&getComputedStyle(c).visibility==='visible').length})
        if(t<8310)requestAnimationFrame(tick)
      }
      tick()
    },performance.now()-start)
    async function pressAction(control, ms) {
      await until(ms-165)
      const b = await control.boundingBox()
      if (!b) throw Error('Action control missing at '+ms)
      await page.mouse.move(b.x+b.width/2,b.y+b.height/2)
      await until(ms)
      await page.mouse.down()
      await until(ms+160)
      await page.mouse.up()
      await until(ms+510)
      await page.mouse.move(380,320)
    }
    async function state(ms,expected) {
      await until(ms)
      const info = await controls.evaluateAll(nodes => nodes.map(el => {
        const r = el.getBoundingClientRect()
        return [el.dataset.state,r.width,r.x+r.width/2,r.y+r.height/2]
      }))
      states.push({ms,info})
      if (info.map(x=>x[0]).join() !== expected) throw Error(mode+' unexpected action state '+JSON.stringify(states))
    }
    try {
      await pressAction(options ? page.getByRole('radio',{name:dark?'Button':'Left'}) : controls.first(),720)
      if (options) {
        await pressAction(page.getByRole('button',{name:dark?'Candy':'Sunset'}),1330)
        await pressAction(controls,2070)
        await until(4830)
        if (!(await page.locator('p').innerText()).includes('Page two')) throw Error('Sweep options did not play')
      } else if (slug.endsWith('-reset')) {
        await state(1400,'pending,idle')
        await state(2130,'success,idle')
        await pressAction(controls.last(),2480)
        await state(3180,'success,pending')
        await state(3850,'success,idle')
        await state(4950,'idle,idle')
        await pressAction(controls.last(),5400)
        await state(7320,'idle,idle')
      } else {
        await state(1430,'pending')
        await state(3230,'success')
        await pressAction(page.locator('button:not([data-glass-host])').first(),7050)
        await state(8000,'idle')
      }
      fs.writeFileSync(base + '-states.json', JSON.stringify(states))
      await until(8330)
      const {waveTrace,actionInput}=await page.evaluate(()=>({waveTrace:window.waveTrace,actionInput:window.actionInput}))
      fs.writeFileSync(base+'-wave.json',JSON.stringify(waveTrace))
      fs.writeFileSync(base+'-input.json',JSON.stringify(actionInput))
    } catch (error) { await done; throw error }
  } else if (field) {
    const input = page.locator('input')
    async function submit(ms) {
      const b = await page.locator('button[type=submit]').boundingBox()
      await until(ms-150)
      await page.mouse.move(b.x+b.width/2,b.y+b.height/2)
      await until(ms)
      await page.mouse.down()
      await until(ms+145)
      await page.mouse.up()
      await until(ms+450)
      await page.mouse.move(380,320)
    }
    await until(500)
    if (slug === 'input-basic') {
      await submit(700)
      await until(1420)
      await input.fill('hollis')
      await submit(2050)
      await until(4840)
      await input.fill('hollis@example.com')
      await submit(5500)
      await until(6900)
      await input.fill('hollis@example.co')
    } else if (slug === 'search-flow') {
      await input.evaluate((el, elapsed) => {
        const start = performance.now() - elapsed
        const rows = window.fieldTrace = []
        function tick() {
          const box = el.getBoundingClientRect()
          const flow = el.parentElement.querySelector('[data-glass-marquee]')
          const run = flow?.getBoundingClientRect()
          rows.push({ms: Math.round(performance.now()-start), width: box.width,
            period:run && run.width/2, x:run && run.x-box.x,
            duration:flow && getComputedStyle(flow).animationDuration, placeholder:el.placeholder, query:el.value})
          if (performance.now()-start < 8100) requestAnimationFrame(tick)
        }
        tick()
      }, performance.now() - start)
      await input.click()
      await input.fill('nawawi')
      await until(1300)
      await page.keyboard.press('Enter')
      await until(7300)
      await input.fill('xyz')
      await until(7930)
      await page.keyboard.press('Escape')
      await until(8150)
      const trace = await page.evaluate(() => window.fieldTrace)
      fs.writeFileSync(base + '-flow.json', JSON.stringify(trace))
      if (!trace.some(t => t.period && t.placeholder.includes('Nawawi'))) throw Error('Expected scrolling search hint')
    } else {
      await input.click()
      await until(3400)
      await page.keyboard.type('n')
      await until(4810)
      await page.keyboard.press('Tab')
      await until(5940)
      await page.keyboard.press('Enter')
      await until(7020)
      await input.fill('xyz')
      await until(7930)
      await page.keyboard.press('Escape')
    }
    console.log(mode, await input.inputValue(), await page.locator('#root').innerText())
  } else if (confirmation) {
    try { await confirmSlide(page, controls, slug.endsWith('-compact'), until) }
    catch (error) { await done; throw error }
    finally { fs.writeFileSync(base+'-pointer.json',JSON.stringify(await page.evaluate(()=>window.confirmInput))) }
  } else if (slider) {
    await scrub(page, boxes, colors, until)
  } else if (tab) {
    await travel(page, controls, boxes, slug.endsWith('-vertical'), until, slug === 'tabs-hold')
  } else if (colors) {
    for (let i = 0; i < 4; ++i) await press(i, 650+850*i, 210, false)
  } else if (isSwitch) {
    await press(0, 650, 210, false, 11)
    await press(0, 1750, 870, true, -11, Array.from({length:22}, (_,i) => [220+i*21,i+1]))
    await press(0, 3350, 215, false, 11, [[175,-2],[193,-6],[209,-9]])
    await press(0, 4500, 80, true, 0, [], true)
  } else {
    await press(0, 650, 210, false)
    await press(1, 1750, 300, true)
    await press(0, 2970, 80, true, 0, [], true)
  }
  const [exit] = await done
  if (exit !== 0) throw Error('Capture failed: ' + exit)
  console.log(mode, 'passed')
  await page.close()
}

async function main() {
  if (prepareOnly) {
    for (const name of names) console.log(await prepare(name.replace(/-dark$/,'')) + (name.endsWith('-dark') ? '?theme=dark' : ''))
    return
  }
  const browser = await chromium.launch({headless:inspectStyles||inspectLayout, channel:'chrome', args:['--window-size=1440,1040','--no-first-run','--disable-features=Translate']})
  try {
    if (inspectLayout) return await require('./inspect-demo-stages.cjs')({browser,prepare,folder,root})
    if (inspectStyles) return await require('./inspect-react-styles.cjs')({browser,prepare,folder,revision,stylePath})
    for (const mode of names.length ? names : modes) {
      await record(browser, mode)
      if (process.env.LOOM_REFERENCE_PROGRESS) fs.appendFileSync(process.env.LOOM_REFERENCE_PROGRESS, mode+'\n')
    }
  } finally {
    await browser.close()
  }
}
main().catch(error => { console.error(error); process.exitCode = 1 })
