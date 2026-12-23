// Same 1440 x 920 desktop viewport, stage, gestures and clock as record-menu.swift.
const {spawn} = require('node:child_process')
const {once} = require('node:events')
const fs = require('node:fs')

module.exports = async function recordMenu(page,mode,title,base) {
  const slug=mode.replace(/-dark$/,'')
  const label={'menu-basic':'More','menu-sides':'Open to the right','menu-options':'View',
    'dropdown-menu-basic':'Options','dropdown-menu-group':'More','dropdown-menu-stretch':'Actions'}[slug]
  const trigger=page.getByRole('button',{name:label,exact:true})
  await trigger.waitFor({timeout:3500})
  await page.evaluate(async()=>{
    // Preserve the size and colour on either side of the real demo instead
    // of extending the gray stage to cover the entire window.
    const root=document.getElementById('root')
    Object.assign(document.body.style,{display:'grid',placeItems:'center',background:'var(--background)'})
    Object.assign(root.style,{minHeight:'340px',width:'740px',height:'auto',padding:'48px'})
    await document.fonts.ready
  })
  await page.mouse.move(60,60)
  await page.waitForTimeout(600)
  const capture=spawn('.build/record-window',[title,base+'.mp4',slug==='menu-options'?'4.6':'3.6'])
  capture.stderr.pipe(process.stderr)
  const done=once(capture,'exit')
  const ready=await Promise.race([once(capture.stdout,'data'),done])
  if(!String(ready[0]).includes('READY')) throw Error(String(ready[0]))
  const start=performance.now()
  const until=async ms=>page.waitForTimeout(Math.max(0,start+ms-performance.now()))
  const rows=()=>page.evaluate(()=>[...document.querySelectorAll('[role^=menu],[role=separator]')]
    .map(el=>{
      const r=el.getBoundingClientRect(), style=getComputedStyle(el)
      return {text:el.innerText,role:el.getAttribute('role'),checked:el.getAttribute('aria-checked'),
        box:[r.x+r.width/2,r.y+r.height/2,r.width,r.height],color:style.color,background:style.backgroundColor}
    }))
  const box=await trigger.boundingBox()
  await until(650)
  await page.mouse.move(box.x+box.width/2,box.y+box.height/2)
  await page.mouse.down()
  await until(735)
  await page.mouse.up()
  await until(1560)
  const data={box,opened:await rows()}
  if(!data.opened.length) throw Error(mode+' did not open')
  let end=1665
  if(slug==='menu-options') {
    for(const name of ['Preview','Size']){
      const b=await page.getByText(name,{exact:true}).first().boundingBox()
      await until(end)
      await page.mouse.move(b.x+b.width/2,b.y+b.height/2)
      await page.mouse.down()
      await until(end+20)
      await page.mouse.up()
      end+=580
    }
    await until(end-100)
    data.changed=await rows()
    for(const label of ['Preview','Size']) {
      if(!data.changed.some(r=>r.text.trim()===label&&r.checked==='true')) throw Error('Not selected '+label)
    }
  }
  await until(end)
  if(slug==='menu-basic'||slug==='dropdown-menu-stretch') await page.mouse.click(478,415,{delay:10})
  else await page.keyboard.press('Escape')
  await until(end+1000)
  if(await page.locator('[role="menu"]:visible').count()) throw Error(mode+' did not close')
  const [code]=await done
  if(code!==0)throw Error('Capture failed '+code)
  fs.writeFileSync(base+'.json',JSON.stringify(data,null,2))
  console.log(mode,'passed')
  await page.close()
}
