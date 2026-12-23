// Compare preview panels separately from the interactive hosts within them.
// Keep the live site's min height and data-bleed selectors from doc-page.tsx.
const fs = require('node:fs')
const path = require('node:path')

module.exports = async function inspect({browser,prepare,folder,root}) {
  const source = fs.readFileSync(path.join(root,'src/site/doc-page.tsx'),'utf8')
  const classes = source.match(/<Stage className="([^"]*min-h-\[340px\][^"]*)"/)?.[1]
  if(!classes) throw Error('Preview layout changed upstream')
  const entries = fs.readdirSync(path.join(root,'src/docs/demos')).filter(f=>f.endsWith('.tsx')).sort()
  const page = await browser.newPage({viewport:{width:1440,height:920},deviceScaleFactor:2})
  const errors = []
  page.on('pageerror',e=>errors.push(e.message))
  const stages = {}
  for(const demo of entries){
    const slug = demo.replace(/^glass-/,'').replace(/\.tsx$/,'')
    await page.goto(await prepare(slug))
    await page.waitForSelector('#root > :not(style):not(script)',{state:'attached',timeout:3500})
    await page.evaluate(async classes=>{
      const root=document.getElementById('root')
      root.className='relative flex items-center justify-center bg-stage '+classes
      // The 1440px docs viewport leaves 742px for the article, including 2px of border.
      Object.assign(root.style,{height:'auto',width:'740px',transform:'none',margin:'0 auto'})
      await document.fonts.ready
      await new Promise(done=>requestAnimationFrame(()=>requestAnimationFrame(done)))
    },classes)
    await page.waitForTimeout(150)
    stages[demo] = await page.evaluate(()=>{
      const box=document.getElementById('root')
      const css=getComputedStyle(box)
      const content=[...box.children].filter(el=>!['absolute','fixed'].includes(getComputedStyle(el).position))
        .filter(el=>el.offsetHeight>0).map(el=>[el.offsetWidth,el.offsetHeight])
      return {height:box.getBoundingClientRect().height,width:box.getBoundingClientRect().width,
        paddingX:parseFloat(css.paddingLeft),paddingY:parseFloat(css.paddingTop),
        minHeight:parseFloat(css.minHeight),content}
    })
    const s=stages[demo]
    if(errors.length||s.height<s.minHeight||s.minHeight!==340||s.width!==740)
      throw Error(demo+' '+JSON.stringify([errors,s]))
    console.log(demo,s.height,s.paddingY,JSON.stringify(s.content))
    fs.writeFileSync(path.join(folder,'react-previews.json'),JSON.stringify(stages,null,2)+'\n')
  }
  await page.close()
}
