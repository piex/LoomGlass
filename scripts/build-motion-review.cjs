// The review page pairs one instrumented demo per component with the corresponding movies.
const fs=require('node:fs'),path=require('node:path')
const [folder,root,out]=process.argv.slice(2)
const read=file=>JSON.parse(fs.readFileSync(path.join(folder,file)))
const web=read('react-styles.json'),app=read('loom-styles.json')
if (web.revision !== require('./check-upstream.cjs')(root))
  throw Error('react-styles.json does not match UPSTREAM_COMMIT. Recapture the reference.')
const components={
 'Button':['button','StageButtonPull','lg_pill_row','Button Edge','Button Edge','圆形按钮从落点起算，宽按钮越过静止边界才受拉。CSS 的 scale 和 translate 同时作用于文字和宿主。Loom 在按下时把局部落点换回窗口坐标，文字、图标与玻璃共用一次形变。','看中间按钮右侧按下、松开再抓住，以及反向拉出时的基线。','engine.ts'],
 'Action Button':['action-button','StageActionButton','lg_surface','Action Button','Actions Motion','按下时图标靠向主体，拖出时分离。按 Geist 实测标签宽度，图标区域从 78 点收至 42 点。部署等待 1.4 秒，成功后与支付按钮共用中心波。','看拖出后合并能否反向，以及文字何时替换。','glass-layer.tsx'],
 'Tabs':['tabs','StageTabs','lg_control_lens','Tabs','Tabs Motion','选中项与移动的玻璃镜片分层。镜片停稳后，文字颜色用 200 毫秒过渡。移动中直接跟随指针。','检查深色模式下 Day 和 Week 选中后是否仍然清晰。按住 Year 时，指针在 2.48 秒移出，2.61 秒才松手。CSV 记录了三个标签的文字亮度。','glass-lens.tsx'],
 'Badge':['badge','StageBadge','lg_surface','Badge','Surfaces Motion','胶囊保持原尺寸，字带经过边缘时折射。New 默认每秒滚动 0.4 圈，悬停在卡片上时逐渐加速到每秒 1.4 圈，边缘高光跟随光标。','看 New 字带掠过边缘的折射与循环衔接。'],
 'Slide to Confirm':['slide-to-confirm','StageSlideToConfirm','lg_control_lens','Confirmation','Confirmation Alignment','轨道和拇指分层绘制。Metal 在拇指内同时绘制图标和橙色反射，松手后图标跟随同一次回弹。','两端都从滑块中心向右拖动 34 点。测量的是 88 × 88 的滑块，按下时扩张的玻璃轮廓和橙色反射请看录像。'],
 'Card':['card','StageCard','lg_dual_cards','Card','Surfaces Motion','天气与日历卡固定，背景色条反向流动。Metal 同时采样两张卡的背板和边缘。','观察同一色条从玻璃外进入卡片时的折射和模糊。'],
 'Slider':['controls/RangeSlider.tsx','StageSlider','lg_control_lens','Slider','Slider Motion','按下时滑块变宽并折射轨道，移动时数字滚动，释放后滑块恢复尺寸。','外框尺寸不随玻璃变化。看拇指边缘与轨道填色的交界。','controls/glass/physics.ts'],
 'Switch':['controls/Switch.tsx','StageSwitch','lg_control_lens','Switch','Control Motion','开关位置、按压和透明度分别变化。滑过中点时按钮变透明，落到端点后恢复磨砂。','看过中点时的底色和松手回弹。','controls/glass/draw.ts'],
 'Checkbox':['controls/Checkbox.tsx','StageCheckbox','lg_control_lens','Checkbox','Control Motion','玻璃盖常驻，底色和勾号在下层改变，标签可单独触发。','比较方角、圆形两种轮廓，注意勾号的出现时间。','controls/glass/draw.ts'],
 'Select':['select','StageSelect','lg_surface','Select','Popup Motion','选项面板从按钮下方出现，连接处先拉长再收窄，关闭时反向播放。','看连接处断开的时刻和选中后回收方向。','glass-popup.tsx'],
 'Button Group':['button-group','StageSplitGroups','lg_surface','Split Buttons','Split Button Alignment','同组项目共用玻璃体。文字、图标和分隔线分别计量，整组围绕共同中心缩放。溢出菜单复用 Menu 的行高、分隔线和高亮。','比较 Follow 和下拉箭头在按压前后的相对位置。'],
 'Dropdown Menu':['dropdown-menu','StageDropdownMenu','lg_surface','Dropdown Menu','Dropdown Menu Motion','Options 从触发器中心展开。宽高和圆角分开变化，文字随后显现。','比较边缘展开与选项出现的先后。','glass-popup.tsx'],
 'Popover':['popover','StagePopover','lg_surface','Popover','Popup Motion','触发器展开为提醒面板，选中后从当前宽度弹回带有新标题的按钮。','观察选中明早后的触发器宽度、文字交接和键盘打开方式。','glass-popup.tsx'],
 'Menu':['menu','StageMenu','lg_surface','Menu','Menu Motion','按钮向锚定方向拉伸，面板和子菜单各自展开，指针离开后按交互状态收回。','比较三个展开方向、选中行和分隔线的出现顺序。','glass-popup.tsx'],
 'Search':['search','StageSearch','lg_surface + lg_field_fade','Search','Fields Motion','空输入框聚焦或悬停 2 秒后，水滴依次分离。外壳走弹簧，文字区用 cubic-bezier(.2,.8,.2,1) 在 500 ms 内收窄，输入后用 248 ms 还原。','打开长文件名后，文字区从 388 缩至 170。溢出时，两份文字间隔 40 像素，以约 44 像素／秒滚动，边缘 14 像素淡出。选择「长提示语」可逐段核对实录。','glass-layer.tsx'],
 'Input':['input','StageInput','lg_surface','Input','Fields Motion','输入框、订阅按钮和验证消息分层。提交无效地址时整行横向抖动，提示跟随切换。','输入行高 48，内部编辑框高 46。订阅成功、再次编辑时，按钮每隔 10 ms 显示下一个字母，单字从 10 像素模糊恢复，常规速度耗时 400 ms。','glass-layer.tsx'],
 'Dialog':['dialog','StageDialog','lg_surface','Dialog Rename','Dialog Motion','弹窗从触发器展开，标题、输入框和底部按钮随面板进入，退出后恢复焦点。','尺寸表测触发器。视频里查看重命名、放弃修改、分享和删除。'],
 'Accordion':['accordion','StageAccordion','lg_accordion','Accordion','Accordion Motion','展开一项时邻项一起移动。当前高度和相邻间距驱动玻璃连接与分离。','看第二项展开与邻项位移是否同步。'],
 'Toast':['toast','StageToast','lg_toast_gather','Toast Gestures','Toast Gestures','通知进入时页面先内聚再向外起波纹。拖动锁定方向，反向施加阻力，释放后回位或滑出。','测量的是 Notify 触发器。切换到异步通知可检查失败、重试、收起和高度变化。','glass-gather.ts'],
 'Date Reel':['date-reel','StageDateReel','lg.drumY','Date Reel','Date Reel Motion','每一行映射到圆柱角度，离开中心时缩小、淡出。松手后各列按速度吸附。','看月份列减速时的行距，以及预设切换时各列落位顺序。'],
 'Carousel':['carousel','StageCarousel','lg.carousel + lg_carousel_bend','Carousel Vertical','Carousel Motion','卡片中心、缩放、透明度和两端折射都由同一条滑动轨迹驱动。鼠标起拖阈值 4 点，松手速度取最近 70 毫秒的采样。点击换页走 ω=5 的临界阻尼弹簧，拖动松手按 0.34 秒响应吸附。','指示条用 400 毫秒的 cubic-bezier(.645,.045,.355,1) 在 8 到 24 点间变化。观察两端的色散、按钮分离和第 4 到第 7 秒的换向。自动播放每页 3 秒，悬停时进度暂停。','glass-layer.tsx'],
 'Sweep':['sweep.ts','StageSweep','lg_sweep_wave','Sweep','Wave Timing','支付等待 600 毫秒，预览等待 300 毫秒。工作完成后，中心波聚拢 250 毫秒，侧向波聚拢 500 毫秒。Swift 计算波前与粒子。Metal 先为新旧页面分别生成模糊层，再按波前的位置混合清晰、近距和远距三种画面。','看金额和下方文字何时切换、浅色模式的暗色粒子、深色的亮芯与窗沿余光。','glass-wave-renderer.ts']
}

const repo='https://github.com/bilalgursen/liquid-glass/blob/'+web.revision+'/src/'
const docPath='Demo/Gallery/Resources/Screens/docs.loom'
const docs=fs.readFileSync(docPath,'utf8').split('\n')
const api=fs.readFileSync('Sources/LoomGlass/Resources/Modules/glass_ui.loom','utf8').split('\n')
const phases=['rest','hover','press','hold','release']
const records={}
const rows=[['component','demo','theme','phase','react_element','loom_id','react_width','react_height','loom_width','loom_height','react_dx','react_dy','loom_dx','loom_dy','css_scale','css_translate','css_font','css_weight','css_line_height','css_radius','css_transition_ms_or_s','layer_note']]
for(const [name, [file,stage,shader,clip,report,logic,check,extra]] of Object.entries(components)){
  const ref=web.components[name],native=app[name]
  const source=file.includes('/')?file:file.endsWith('.ts')?'glass-'+file:'glass-'+file+'.tsx'
  const files=[source,extra].filter(Boolean).map(x=>'components/liquid-glass/'+x)
  const demo='docs/demos/'+(file.startsWith('controls/')?'':'glass-')+ref.slug+'.tsx'
  files.push(demo)
  if(name==='Button Group') files.push('components/liquid-glass/glass-menu.tsx','components/liquid-glass/glass-popup.tsx')
  if(name==='Carousel') files.push('docs/demos/glass-carousel-basic.tsx')
  if(name==='Action Button'||name==='Sweep'){
    for(const source of ['glass-sweep.ts','glass-wave-model.ts','glass-wave-renderer.ts','dom-snapshot.ts']){
      const file='components/liquid-glass/'+source
      if(!files.includes(file)) files.push(file)
    }
    if(name==='Sweep') files.push('docs/demos/glass-sweep-options.tsx')
  }
  for(const f of files) if(!fs.existsSync(path.join(root,'src',f))) throw Error(f)
  const line=docs.findIndex(l=>l.startsWith('component '+stage+'('))+1
  if(!line||!fs.existsSync(path.join(out,clip+' Comparison.mp4'))||
      report&&!fs.existsSync(path.join(out,report+'.csv'))) throw Error(name+' links')
  const sample='Demo/Gallery/Resources/Examples/'+name.toLowerCase().replaceAll(' ','-')+'.loom'
  const control='Glass'+name.replace(' to ',' To ').replaceAll(' ','')
  const apiLine=api.findIndex(l=>l.startsWith('component '+control+'('))+1
  if(!apiLine||!fs.readFileSync(sample,'utf8').includes(control+'(')) throw Error(name+' public example')
  const data=records[name]={stage,shader,clip,report,logic,check,line,id:native.id,slug:ref.slug,files,
      sample,control,apiLine}
  for(const theme of ['light','dark']){
    const web0=ref[theme].rest.target.bounds,app0=native[theme].rest
    data[theme]=phases.map(phase=>{
      const point=ref[theme][phase],r=point.target.bounds,a=native[theme][phase],css=point.target.css
      if(!a||!r||![...a,...r].every(Number.isFinite)) throw Error(name+' '+phase+' missing')
      const shifts=[r[0]-web0[0],r[1]-web0[1],a[0]-app0[0],a[1]-app0[1]].map(x=>+x.toFixed(3))
      const radius=parseFloat(css.borderRadius)>1e5?'full':css.borderRadius
      const details=[css.scale,css.translate,css.fontSize,css.fontWeight,css.lineHeight,radius,css.transitionDuration]
      rows.push([name,ref.slug,theme,phase,point.target.tag,native.id,...r.slice(2),...a.slice(2),...shifts,...details,check])
      return {r:r.slice(2),a:a.slice(2),shifts,css:{...css,borderRadius:radius},panel:point.overlay?.bounds.slice(2)}
    })
  }
}
if(Object.keys(records).length!==22) throw Error('Missing component')
// Use encoded video PTS for the rate and the two independent trace clocks
// for the first active sample. These clocks have different time origins.
const flowFile=path.join(out,'Search Flow.csv')
if(fs.existsSync(flowFile)){
  const [header,...values]=fs.readFileSync(flowFile,'utf8').trim().split(/\r?\n/).map(line=>line.split(','))
  const trace=values.map(row=>Object.fromEntries(header.map((k,i)=>[k,row[i]])))
  function measure(mode,renderer){
    const rows=trace.filter(v=>v.demo===mode&&v.renderer===renderer)
    if(!rows.length) throw Error('Missing Search Flow samples for '+mode+' '+renderer)
    const time=rows.reduce((sum,v)=>sum+Number(v.end_pts)-Number(v.start_pts),0)
    const pixels=rows.reduce((sum,v)=>sum+Number(v.travel_px),0)
    return {start:Number(rows[0].first_active_sample_ms),width:Number(rows[0].editor_width),
            speed:Number((pixels/time).toFixed(2))}
  }
  records.Search.flow=['search-flow','search-flow-dark'].map(mode=>({
    react:measure(mode,'React'),loom:measure(mode,'Loom')
  }))
}
// Report the scope of each measurement. Geometry, button lettering and
// the timing of a colour peak are independent observations, with no overall score.
function evidenceCSV(name,columns) {
  const file=path.join(out,name+'.csv')
  if(!fs.existsSync(file)) return []
  const [head,...values]=fs.readFileSync(file,'utf8').trim().split(/\r?\n/)
  if(head!==columns) throw Error('Unexpected columns in '+file)
  // The two capture tools write unquoted names without commas.
  return values.map(line=>{
    const fields=line.split(',')
    if(fields.length!==columns.split(',').length) throw Error('Unexpected row in '+file)
    return fields
  })
}
function resizeEvidence(file) {
  const rows=evidenceCSV(file,'component,demo,theme,window_width,reference_x,reference_width,reference_height,app_x,app_width,app_height,delta_x,delta_width,delta_height')
  if(!rows.length) return null
  const seen=new Set()
  let within=0
  for(const [slug,demo,theme,width,...metrics] of rows){
    const id=[slug,demo,theme,width].join('/')
    if(seen.has(id)||!['light','dark'].includes(theme)||![1120,1279,1280,1320,1368,1440].includes(+width)||
       !metrics.every(v=>v.length&&Number.isFinite(+v))||
       [0,1,2].some(i=>Math.abs(metrics[i+3]-metrics[i]-metrics[i+6])>1e-5))
      throw Error('Invalid resize measurement '+id)
    seen.add(id)
    if(metrics.slice(6).every(v=>Math.abs(+v)<=1)) within++
  }
  if(rows.length!==56*6*2) throw Error('Missing resize data in '+file)
  return {count:rows.length,within}
}
function badgeColors(file) {
  const rows=evidenceCSV(file,'demo,text,samples,outline_dx_px,outline_dy_px,mean_frame_rgb_mae,inner_red_delta,inner_green_delta,inner_blue_delta')
  if(!rows.length) return null
  const colors=rows.filter(([demo])=>demo==='badge-colors'||demo==='badge-colors-dark')
  const names=new Set(colors.map(([demo,name])=>demo+'/'+name))
  if(colors.length!==6||names.size!==6||colors.some(v=>!Number.isFinite(+v[5])))
    throw Error('Incomplete color measurements in '+file)
  return Number((colors.reduce((sum,row)=>sum+Number(row[5]),0)/colors.length).toFixed(2))
}
const badges=badgeColors('Badge Alignment')
const previousBadges=badgeColors('Badge Alignment Before')
const resize=resizeEvidence('Preview Resize')
const previousResize=resizeEvidence('Preview Resize Before')
const tour=evidenceCSV('Component Tour','page,theme,component,first_frame_s,verified_frame_s')
if(tour.length){
  if(tour.length!==44) throw Error('Expected all 22 articles in both themes')
  let previous=-1
  for(const [index,[page,theme,raw,start,settled]] of tour.entries()){
    const title=raw.replace(/^"|"$/g,'')
    const model=records[title]
    if(!model||+page!==index%22+1||theme!==(index<22?'light':'dark')||
       !(+start>previous&&+settled-Number(start)>=.149)||model.tour?.[theme]){
      throw Error('Invalid component tour entry '+raw+' '+theme)
    }
    previous=+settled
    model.tour??={}
    model.tour[theme]={first:+start,settled:+settled}
  }
}
// Compare a long trace with the single release sample above. Both the raw
// clocks and the state-relative errors are useful when a resize starts late.
const shapeTrace=evidenceCSV('Action Bounds','demo,phase,react_start_ms,loom_start_ms,start_delta_ms,span_ms,raw_mae_w_pt,raw_mae_h_pt,relative_mae_w_pt,relative_mae_h_pt,relative_p95_w_pt,relative_p95_h_pt,react_last_w_pt,loom_last_w_pt')
const captionTrace=evidenceCSV('Sweep Lettering','demo,phase,region,time_s,react_pts,loom_pts,dx_pt,dy_pt,rgb_mae,best_fit_rgb_mae')
if(shapeTrace.length){
  for(const [component,slug] of [['Action Button','action-button-basic'],['Sweep','sweep-basic']]){
    records[component].motion={}
    for(const theme of ['light','dark']){
      const demo=slug+(theme==='dark'?'-dark':'')
      const samples=shapeTrace.filter(row=>row[0]===demo&&row[1]==='success')
      if(samples.length!==1) throw Error('Missing success bounds for '+demo)
      const row=samples[0]
      const trace={lag:+row[4],span:+row[5],raw:+row[6],relative:+row[8],p95:+row[10]}
      if(!Object.values(trace).every(Number.isFinite)) throw Error('Invalid success bounds for '+demo)
      if(component==='Sweep'&&captionTrace.length){
        const rows=captionTrace.filter(x=>x[0]===demo)
        if(rows.length!==4) throw Error('Missing amount or caption measurement for '+demo)
        trace.maxOffset=Math.max(...rows.flatMap(x=>[Math.abs(+x[6]),Math.abs(+x[7])]))
      }
      records[component].motion[theme]=trace
    }
  }
}
// The main layout check always keeps its unadjusted release sample. Independently,
// match each repeat to a native frame by the age of the width transition alone.
const repeats=evidenceCSV('Sweep Timing','theme,run,click_to_sample_ms,click_to_paid_ms,last_raf_ms,label_width_age_ms,react_width,react_height,loom_width,loom_height,abs_width_delta')
if(repeats.length&&app.Sweep.lightWidthFrames&&app.Sweep.darkWidthFrames){
  const result=['theme,run,react_click_ms,loom_release_ms,react_age_ms,loom_age_ms,react_width,loom_width,react_height,loom_height,raw_width_error,matched_width_error,matched_height_error']
  records.Sweep.progress={}
  for(const theme of ['light','dark']){
    const frames=Object.values(app.Sweep[theme+'WidthFrames'])
    const subset=repeats.filter(row=>row[0]===theme)
    if(!frames.length||!subset.length) throw Error('No width samples for '+theme)
    const summary={count:subset.length,raw:0,matched:0}
    for(const row of subset){
      const [run,elapsed,,,age,w,h,,,raw]=row.slice(1).map(Number)
      const [release,time,width,height]=frames.reduce((a,b)=>Math.abs(a[1]-age)<=Math.abs(b[1]-age)?a:b)
      if(![run,elapsed,age,w,h,raw,release,time,width,height].every(Number.isFinite)||
         age<0||Math.abs(time-age)>1000/120+.01) throw Error('Missing native width sample at '+age+' ms')
      const delta=Math.abs(w-width)
      summary.raw=Math.max(summary.raw,raw)
      summary.matched=Math.max(summary.matched,delta)
      result.push([theme,run,...[elapsed,release,age,time,w,width,h,height,raw,delta,Math.abs(h-height)]
        .map(v=>v.toFixed(4))].join(','))
    }
    records.Sweep.progress[theme]=summary
  }
  if(result.length!==repeats.length+1) throw Error('Unexpected appearance in Sweep Timing')
  fs.writeFileSync(path.join(out,'Sweep Progress.csv'),result.join('\n')+'\n')
}
function runs(name){
  const rows=evidenceCSV(name,'recording,pending_ms,success_ms,wave_duration_ms,max_state_gap_ms,state_gap_at_ms,max_movie_gap_through_crest_ms,result')
  if(!rows.length) return
  const gaps=rows.map(r=>Number(r[4]))
  if(!gaps.every(Number.isFinite)) throw Error('Missing state samples for '+name)
  return {count:gaps.length,pauses:gaps.filter(x=>x>150).length,worst:Math.max(...gaps)}
}
const before=runs('Deployment Runs Before'),now=runs('Deployment Runs')
if(before&&now) records['Action Button'].runs={before,now}
if(['Deployment Seam.mp4','Deployment Seam.csv'].every(file=>fs.existsSync(path.join(out,file))))
  records['Action Button'].galleryReplay=true
const layout={count:0,within:0,tolerance:1,outliers:[]}
for(const [name,data] of Object.entries(records)) for(const theme of ['light','dark']){
  for(const [index,v] of data[theme].entries()){
    const [dx,dy,x,y]=v.shifts
    const errors=[v.a[0]-v.r[0],v.a[1]-v.r[1],x-dx,y-dy]
    v.maxError=Math.max(...errors.map(Math.abs))
    layout.count++
    if(v.maxError<=layout.tolerance) layout.within++
    else layout.outliers.push({name,theme,index,error:v.maxError})
  }
}
const wavePeaks=evidenceCSV('Wave Timing','demo,reference_peak_s,native_peak_s,delta_ms').map(v=>Math.abs(+v[3]))
const content=evidenceCSV('Button Alignment','demo,button,time_ms,content_dx,content_dy,correlation,reference_pts,native_pts,comparison,comparison_frame,estimated_lens_dx,estimated_lens_dy,max_threshold_spread')
const playRows=evidenceCSV('Button Play Tracking','demo,time_ms,reference_pts,native_pts,raw_dx,raw_dy,lens_dx,lens_dy,relative_dx,relative_dy,content_correlation,min_rim_correlation,search_limit')
let play=null
if(playRows.length) {
  const clips=content.filter(row=>row[0].startsWith('button-clear'))
  if(clips.length!==playRows.length) throw Error('Missing Play motion samples')
  let max=0,limited=0
  for(const [i,[scene,ms,...values]] of playRows.entries()) {
    const [,name,time,x,y,,web,app]=clips[i]
    if(scene!==clips[i][0]||name!=='Play'||time!==ms||web!==values[0]||app!==values[1]||x!==values[2]||y!==values[3]||
       !values.every(v=>v.length&&Number.isFinite(+v))) throw Error('Inconsistent Play tracking at '+ms+'ms')
    max=Math.max(max,Math.abs(+x),Math.abs(+y))
    limited+=Number(values.at(-1))
  }
  play={samples:playRows.length,max,limited}
}
const median=items=>{
  const v=items.sort((a,b)=>a-b)
  return (v[Math.floor((v.length-1)/2)]+v[Math.floor(v.length/2)])/2
}
const groups=new Map()
const excursions=[]
let maxOffset=0
for(const [scene,button,time,x,y,correlation,web,app,clip,frame,...estimate] of content){
  const dark=scene.endsWith('-dark')
  const sample=+frame-(dark?258:0)
  if(![time,x,y,correlation,web,app,frame].every(v=>v.length&&Number.isFinite(+v))||
      !Number.isInteger(sample)||sample<0||sample>=258||
      Math.abs((sample+3)*1000/60-time)>.051||
      Math.max(+web,+app)>(sample+3)/60+.000001)
    throw Error('Invalid comparison time for '+scene+' at '+time+'ms')
  const key=scene+'/'+button
  if(!groups.has(key)) groups.set(key,[])
  const offset=Math.max(Math.abs(+x),Math.abs(+y))
  if(offset>1) {
    const lens=estimate.some(Boolean)?estimate.map(Number):null
    if(lens&&(!estimate.every(Boolean)||!lens.every(Number.isFinite)||lens[2]<0))
      throw Error('Invalid lens movement in '+scene)
    excursions.push({clip,button,dark,ms:+time,frame:+frame,dx:+x,dy:+y,web:+web,app:+app,lens})
  }
  maxOffset=Math.max(maxOffset,offset)
  groups.get(key).push([+x,+y])
}
if(![...wavePeaks,maxOffset].every(Number.isFinite)) throw Error('Invalid capture measurement')
const centered=[...groups.values()].filter(points=>[0,1].every(i=>median(points.map(p=>p[i]))===0))
const windows=evidenceCSV('Window Frames','recording,frames,min_luma_span,min_ink_blocks,min_light_blocks,suspect_frames,sha256')
let windowFrames=null
if(windows.length){
  const names=new Set()
  let total=0
  for(const [name,frames,span,ink,light,suspect,hash] of windows){
    if(!name||names.has(name)||!/^[0-9a-f]{64}$/.test(hash)||
       ![frames,span,ink,light,suspect].every(v=>/^\d+$/.test(v))||
       +frames<1||+span<40||+span>255||+ink<10||+light<10||+suspect!==0)
      throw Error('Check original window frames for '+name)
    names.add(name)
    total+=+frames
  }
  if(![132,146].includes(names.size)) throw Error('Incomplete window recording set')
  windowFrames={count:names.size,total}
}
const plusRows=evidenceCSV('Button Plus','source,recording,frame,pts,glass_x,glass_y,plus_x,plus_y,relative_x,relative_y,glass_spread,plus_spread')
let plus=null
if(plusRows.length){
  const offsets=[],movies=new Set(),seen=new Set()
  for(const [source,name,frame,...fields] of plusRows){
    const [time,x,y,u,v,dx,dy,s,t]=fields.map(Number)
    const key=name+'/'+frame
    if(!['React','Loom'].includes(source)||!name||seen.has(key)||!/^\d+$/.test(frame)||
       !fields.every(v=>v.length&&Number.isFinite(+v))||time<.88||time>=1.45||s<0||t<0||
       Math.abs(u-x-dx)>.0002||Math.abs(v-y-dy)>.0002)
      throw Error('Invalid plus position at '+key)
    seen.add(key)
    if(source==='Loom'){
      movies.add(name)
      offsets.push(Math.max(Math.abs(dx),Math.abs(dy)))
    }
  }
  if(!movies.size||offsets.length===plusRows.length) throw Error('Expected React and Loom measurements for the plus')
  plus={runs:movies.size,frames:offsets.length,within:offsets.filter(v=>v<=1).length,max:Math.max(...offsets)}
}
const evidence={layout,play,resize,previousResize,badges,previousBadges,windowFrames,plus,
  wave:wavePeaks.length?{count:wavePeaks.length,min:Math.min(...wavePeaks),max:Math.max(...wavePeaks)}:null,
  lettering:content.length?{samples:content.length,count:groups.size,centered:centered.length,beyondPixel:excursions.length,maxOffset,excursions}:null}
const fonts={geist:web.font,calSans:web.display,geistMono:web.mono}
const study={repo,docPath,revision:web.revision,css:web.css,fonts,version:web.browser,records,evidence}
fs.writeFileSync(path.join(out,'React Motion.js'),'window.glassStudy='+JSON.stringify(study)+'\n')
fs.writeFileSync(path.join(out,'React Motion.csv'),'\ufeff'+rows.map(row=>row.map(v=>'"'+String(v).replaceAll('"','""')+'"').join(',')).join('\r\n')+'\r\n')
fs.copyFileSync(path.join(__dirname,'motion-review.html'),path.join(out,'Motion Review.html'))
console.log('Verified',Object.keys(records).length,'component mappings and',rows.length-1,'paired samples')
