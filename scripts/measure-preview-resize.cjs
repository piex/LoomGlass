// Run the bundled TSX demos inside the site's real desktop flex layout.
// Keep the sidebar and table of contents empty. Their flex-bases and gutters
// come from the upstream classes, including the 1280px visibility change.
const {mkdirSync, readFileSync, writeFileSync} = require('node:fs')
const path = require('node:path')
const {pathToFileURL} = require('node:url')
const {chromium} = require('playwright-core')
const [folder, output] = process.argv.slice(2)
if (!folder || !output || !process.env.REFERENCE_ROOT)
  throw Error('Usage: REFERENCE_ROOT=... node scripts/measure-preview-resize.cjs <React export> <reports>')

require('./check-upstream.cjs')(process.env.REFERENCE_ROOT)
const read = name => readFileSync(path.join(process.env.REFERENCE_ROOT, 'src/site', name+'.tsx'), 'utf8')
const doc = read('doc-page')
function classes(pattern, source=doc) {
  const match = source.match(pattern)
  if (!match) throw Error('Cannot find the upstream layout class for '+pattern)
  return match[1]
}
const css = {
  column: classes(/export const column = '([^']+)'/, read('chrome')) +
    classes(/<div className=\{\x60\$\{column\}([^\x60]+)\x60\}>/),
  side: classes(/<aside className="([^"]+lg:flex[^"]*)"/),
  main: classes(/<main className="([^"]+)"/),
  frame: classes(/<div className="([^"]+)">\s*<article/),
  article: classes(/<article className="([^"]+)"/),
  toc: classes(/<aside className="([^"]+xl:block[^"]*)"/),
  tabs: classes(/<Tabs defaultValue="preview" className=\{cn\('([^']+)'/),
  stage: classes(/<Stage className="([^"]*min-h-\[340px\][^"]*)"/)
}

async function mount(page, demo) {
  const file = demo.replace(/^glass-/, '').replace(/\.tsx$/, '.html')
  await page.goto(pathToFileURL(path.resolve(folder, file)).href)
  await page.waitForSelector('#root > :not(style):not(script)', {state:'attached', timeout:5000})
  await page.evaluate(async css => {
    function block(parent, classes, tag='div') {
      const el = document.createElement(tag)
      el.className = classes
      parent.append(el)
      return el
    }
    const root = document.getElementById('root')
    const frame = block(document.body, css.column)
    block(frame, css.side, 'aside')
    const main = block(block(frame, css.main, 'main'), css.frame)
    const article = block(main, css.article, 'article')
    block(main, css.toc, 'aside')
    block(article, css.tabs).append(root)
    root.className = 'relative flex items-center justify-center bg-stage '+css.stage
    Object.assign(root.style,{height:'auto', width:'auto', transform:'none', margin:'0'})
    await document.fonts.ready
  }, css)
}

async function main() {
  const widths = [1440,1120,1279,1280,1320,1368]
  const cases = []
  for (const theme of ['light','dark']) {
    for (const width of theme==='light' ? widths : [...widths].reverse())
      cases.push({theme, width, stages:{}})
  }
  const baseline = JSON.parse(readFileSync(path.join(folder,'react-previews.json'),'utf8'))
  const demos = Object.keys(baseline).sort()
  const browser = await chromium.launch({channel:'chrome',headless:true,args:['--allow-file-access-from-files']})
  try {
    const page = await browser.newPage({viewport:{width:1440,height:920}, deviceScaleFactor:2})
    const errors = []
    page.on('pageerror', e => errors.push(e.message))
    for (const demo of demos) {
      await mount(page, demo)
      for (const {theme, width, stages} of cases) {
        await page.setViewportSize({width, height:920})
        const stage = await page.evaluate(async theme => {
          document.documentElement.dataset.theme = theme
          document.documentElement.classList.toggle('dark', theme==='dark')
          // Allow ResizeObserver and the following React commit to finish.
          for (let i=0; i<3; i++) await new Promise(requestAnimationFrame)
          const {x, width, height} = document.getElementById('root').getBoundingClientRect()
          return {x, width, height}
        }, theme)
        if (errors.length) throw Error(demo+' '+errors.join('\n'))
        if (stage.height<340 || stage.width<=0 ||
            (width===1440 && (stage.width!==baseline[demo].width || Math.abs(stage.height-baseline[demo].height)>1)))
          throw Error(demo+' invalid stage at '+width+' in '+theme+' '+JSON.stringify(stage))
        stages[demo] = stage
      }
    }
    mkdirSync(output,{recursive:true})
    writeFileSync(path.join(output,'react-resize.json'),JSON.stringify(cases))
    console.log(demos.length+' demos × '+widths.length+' sizes × 2 themes')
  } finally {
    await browser.close()
  }
}
main().catch(e=>{console.error(e);process.exitCode=1})
