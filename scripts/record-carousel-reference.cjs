// A dedicated React demo in the same 740 px wide stage as /docs/carousel.
// Keep the carousel off-screen until ScreenCaptureKit starts, so its first
// intersection and the glass controls' arrival are in the movie.
const plan = require('./carousel-gestures.json')
const {spawn} = require('node:child_process')
const {once} = require('node:events')
const fs = require('node:fs')
module.exports = async function recordCarousel(page, mode, title, base) {
  const vertical=mode.startsWith('carousel-vertical')
  const root=page.locator('[data-glass-carousel]')
  await root.waitFor({state:'attached'})
  await page.evaluate(()=>document.fonts.ready)
  await page.mouse.move(20,20)
  await page.waitForTimeout(240)
  const capture=spawn('.build/record-window',[title,base+'.mp4',String(plan.end/1000+0.3)])
  capture.stderr.pipe(process.stderr)
  const done=once(capture,'exit')
  const ready=await Promise.race([once(capture.stdout,'data'),done])
  if(!String(ready[0]).includes('READY'))throw Error('No browser window for '+title)
  const start=performance.now()
  const until = ms=>page.waitForTimeout(Math.max(0,ms-performance.now()+start))
  const events=[]
  try {
    await until(plan.reveal)
    await root.evaluate((root,[elapsed,end,vertical])=>{
      const epoch=performance.now()-elapsed
      const view=root.querySelector('[data-glass-carousel-frame]').firstElementChild
      const items=[...root.querySelectorAll('[data-glass-carousel-item]')]
      const dots=()=>[...root.querySelectorAll('[data-glass-carousel-dot]')]
      const controls=root.querySelector('[data-glass-carousel-controls]')
      const pos=r=>vertical?r.y+r.height/2:r.x+r.width/2
      const rows=window.carouselRows=[]
      document.getElementById('root').style.transform='none'
      function tick(now){
        const ds=dots()
        const box=view.getBoundingClientRect()
        const place=items.map(x=>pos(x.firstElementChild.getBoundingClientRect())-pos(box))
        const selected=items.findIndex(i=>i.hasAttribute('data-active'))
        const widths=ds.map(x=>x.firstElementChild.getBoundingClientRect()[vertical?'height':'width'])
        const drop=root.querySelector('[data-glass-drop]')
        const cs=getComputedStyle(controls)
        const amount=Number(getComputedStyle(root).getPropertyValue('--carousel-progress'))
        rows.push({ms:performance.now()-epoch,selected,place,widths,amount,
          opacity:Number(cs.opacity),rise:parseFloat(cs.translate.split(' ')[1])||0,
          out:drop?parseFloat(getComputedStyle(drop).getPropertyValue('--glass-drop-out'))||0:1,
          playing:root.hasAttribute('data-playing'),paused:root.hasAttribute('data-paused')})
        if(now-epoch<end)requestAnimationFrame(tick)
      }
      requestAnimationFrame(tick)
    },[performance.now()-start,plan.end,vertical])
    const area=await root.locator('[data-glass-carousel-frame]').first().boundingBox()
    const center={x:area.x+area.width/2,y:area.y+area.height/2}
    const move=(p,offset)=>page.mouse.move(p.x+(vertical?0:offset),p.y+(vertical?offset:0))
    const state=async label=>{
      const row=await page.evaluate(()=>window.carouselRows.at(-1))
      events.push([label,row.ms,row.selected,row.playing,row.paused])
    }
    async function click(at,p,offset=0) {
      await until(at-120)
      if(typeof p==='string'){
        const b=await root.locator(p).boundingBox()
        p={x:b.x+b.width/2,y:b.y+b.height/2}
      }
      await move(p,offset)
      await until(at)
      await page.mouse.down()
      await until(at+80)
      await page.mouse.up()
    }
    await until(1970)
    await state('initial')
    await click(plan.neighbor,center,vertical?222:286)
    await until(plan.drag-250)
    await state('neighbor')
    await move(center,vertical?-38:-44)
    await until(plan.drag)
    await page.mouse.down()
    const moves=[]
    for(let i=1;i<=18;i++){
      await until(plan.drag+i*plan.dragDuration/18)
      moves.push(move(center,(vertical?-38:-44)+plan.dragBy*i/18))
    }
    await until(plan.drag+plan.dragDuration+plan.dragHold)
    await Promise.all([...moves,page.mouse.up()])
    await until(plan.dot-250)
    await state('drag')
    await click(plan.dot,'[aria-label="Slide '+(plan.dotIndex+1)+'"]')
    await until(plan.previous-300)
    await state('indicator')
    async function step(at,previous){
      if(vertical) await click(at,'[aria-label="'+(previous?'Previous':'Next')+' slide"]')
      else{
        await until(at-100)
        await root.locator('[data-glass-carousel-dot][data-selected]').focus()
        await until(at)
        await page.keyboard.press(previous?'ArrowLeft':'ArrowRight')
      }
    }
    await step(plan.previous,true)
    await until(plan.next-300)
    await state('previous')
    await step(plan.next,false)
    await until(plan.play-300)
    await state('next')
    await click(plan.play,'[data-glass-carousel-play]')
    await until(plan.exit)
    await page.mouse.move(20,20)
    await until(plan.hover-90)
    await state('running')
    await until(plan.hover)
    await move(center,0)
    await until(plan.leave-90)
    await state('hover')
    await until(plan.leave)
    await page.mouse.move(20,20)
    await until(plan.pause-400)
    await state('rotated')
    await click(plan.pause,'[data-glass-carousel-play]')
    await until(plan.end)
    await state('paused')
    const rows=await page.evaluate(()=>window.carouselRows)
    fs.writeFileSync(base+'.trace.json',JSON.stringify({area,events,rows}))
    console.log(mode,events.map(([label,ms,x,r,p])=>[label,x,r,p]))
    if(events.map(e=>e[2]).join()!=='1,2,1,4,3,4,4,4,5,5'||!events[6][3]||!events[7][4]||events[9][3])
      throw Error('Unexpected carousel interaction in '+mode)
  } finally {
    const [exit]=await done
    if(exit!==0)throw Error('Window capture failed: '+exit)
    await page.close()
  }
}
