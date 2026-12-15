// Distances are CSS pixels. Lock intent for the lifetime of the gesture:
// a pinch cannot also scroll, and lifting fingers cannot turn a swipe into a tap.
export function gestures(surface, left, right, emit, settings, rail, onRailTap) {
  const points = new Map()
  let mode='none', key=null, buttonId, since=0, prev, hold, animation, vx=0, vy=0, last=0, maxTravel=0
  let pairFrame, origin, span=0, zoomBase=0, lastZoom=-Infinity, canRightClick=false
  let slider=null
  const indicate = () => {
    left.classList.toggle('held', key==='left' || mode==='drag')
    right.classList.toggle('held', key==='right')
    surface.dataset.mode=mode
  }
  const halt=()=>{
    clearTimeout(hold)
    cancelAnimationFrame(animation)
    cancelAnimationFrame(pairFrame)
    pairFrame=undefined
  }
  function releaseSlider(){
    if(!slider)return
    cancelAnimationFrame(slider.frame)
    slider=null
    rail.classList.remove('held')
    rail.style.removeProperty('--offset')
  }
  const reset=()=>{
    halt()
    const held=mode==='drag'||key==='left'
    releaseSlider()
    points.clear();key=null;buttonId=null;mode='none';indicate()
    if(held)emit('up')
  }
  const center=()=>{
    let x=0,y=0
    for(const p of points.values()){x+=p.x;y+=p.y}
    return {x:x/points.size,y:y/points.size}
  }
  const distance=(a,b)=>Math.hypot(a.x-b.x,a.y-b.y)
  function glide(){
    if(Math.hypot(vx,vy)<0.12)return
    let t=performance.now()
    function frame(now){
      const dt=Math.min(32,Math.max(1,now-t)); t=now
      const decay=Math.exp(-dt/165)
      emit('scroll',vx*(1-decay)*165,vy*(1-decay)*165)
      vx*=decay;vy*=decay
      if(Math.hypot(vx,vy)>.035) animation=requestAnimationFrame(frame)
    }
    animation=requestAnimationFrame(frame)
  }
  function start(e){
    e.preventDefault()
    if(slider||key==='right'||mode==='ignore'||points.has(e.pointerId))return
    halt()
    surface.setPointerCapture(e.pointerId)
    points.set(e.pointerId,{x:e.clientX,y:e.clientY,x0:e.clientX,y0:e.clientY})
    last=performance.now()
    if(points.size===1){
      since=last;maxTravel=0;mode=key==='left'?'move':'candidate'
      if(!key) hold=setTimeout(()=>{
        if(mode==='candidate' && points.size===1){
          mode='drag';emit('down');indicate()
        }
      },370)
    }else if(points.size===2&&mode!=='drag'&&!key){
      canRightClick=maxTravel<4&&last-since<180
      mode='two';vx=vy=0
      span=zoomBase=distance(...points.values())
    }else if(points.size===3 && (mode==='two'||(mode==='scroll'&&last-since<180&&maxTravel<32))){
      // Fingers rarely land in the same frame. Discard velocity from a brief
      // two-finger lead-in and measure from the moment all three are down.
      mode='three';vx=vy=0
    }else{
      const held=mode==='drag'||key==='left'
      key=null;mode='ignore'
      if(held)emit('up')
    }
    for(const p of points.values()){p.x0=p.x;p.y0=p.y}
    prev=origin=center();indicate()
  }
  function pair(){
    pairFrame=undefined
    if(points.size!==2||!['two','scroll','pinch'].includes(mode))return
    const [a,b]=points.values(), pos=center(), now=performance.now()
    const gap=distance(a,b), spread=Math.abs(gap-span), pan=distance(pos,origin)
    if(mode==='two'){
      if(spread>=13 && spread>pan*1.15)mode='pinch'
      else if(pan>=5 && (spread<5 || pan>spread))mode='scroll'
      else return
      indicate()
    }
    if(mode==='pinch'){
      const delta=gap-zoomBase
      if(Math.abs(delta)>=(zoomBase===span?13:24) && now-lastZoom>=75){
        lastZoom=now;zoomBase=gap
        surface.dataset.zoom=delta>0?'in':'out'
        emit(delta>0?'zoomIn':'zoomOut')
      }
      return
    }
    const factor=settings.natural?1.45:-1.45
    const x=(pos.x-prev.x)*factor,y=(pos.y-prev.y)*factor
    if(x===0&&y===0)return
    const dt=Math.min(50,Math.max(4,now-last)),weight=1-Math.exp(-dt/44)
    prev=pos;last=now
    vx+=weight*(Math.max(-2.6,Math.min(2.6,x/dt))-vx)
    vy+=weight*(Math.max(-2.6,Math.min(2.6,y/dt))-vy)
    emit('scroll',x,y)
  }
  function swipe(){
    const pos=center(),x=pos.x-origin.x,y=pos.y-origin.y
    const horizontal=Math.abs(x)>Math.abs(y),major=horizontal?x:y,minor=horizontal?y:x
    if(Math.abs(major)<34||Math.abs(major)<1.35*Math.abs(minor))return
    for(const p of points.values()){
      if((horizontal?p.x-p.x0:p.y-p.y0)*Math.sign(major)<14)return
    }
    const action=horizontal?(x<0?'nextSpace':'previousSpace'):(y<0?'missionControl':'appWindows')
    mode='swiped';surface.dataset.swipe=action;indicate()
    emit(action)
  }
  function move(e){
    const p=points.get(e.pointerId)
    if(!p || mode==='ignore'||mode==='swiped')return
    p.x=e.clientX;p.y=e.clientY
    maxTravel=Math.max(maxTravel,Math.hypot(p.x-p.x0,p.y-p.y0))
    if(mode==='three')return swipe()
    if(points.size===2){
      // A browser sends one pointermove per finger. Measure the pair together
      // to avoid interpreting the first half of a parallel stroke as a pinch.
      if(pairFrame===undefined)pairFrame=requestAnimationFrame(pair)
      return
    }
    if(mode==='candidate'){
      if(maxTravel<4)return
      clearTimeout(hold);mode='move';indicate()
    }
    const pos=center(),now=performance.now(),dt=Math.min(50,Math.max(4,now-last))
    const x=pos.x-prev.x,y=pos.y-prev.y
    prev=pos;last=now
    if(x===0&&y===0)return
    const speed=Math.hypot(x,y)/dt
    const gain=settings.speed*(0.88+2.65*speed*speed/(speed*speed+0.48))
    emit('move',x*gain,y*gain)
  }
  function end(e){
    if(!points.has(e.pointerId))return
    clearTimeout(hold)
    if(pairFrame!==undefined){cancelAnimationFrame(pairFrame);pair()}
    const now=performance.now()
    if(mode==='drag')emit('up')
    if(mode==='candidate'&&now-since<350&&maxTravel<4&&!key)emit('tap')
    if(mode==='two'&&canRightClick&&now-since<300&&maxTravel<4)emit('right')
    if(mode==='scroll'&&now-last<65)glide()
    points.delete(e.pointerId)
    mode=points.size?'ignore':'none';indicate()
  }
  surface.onpointerdown=start
  surface.onpointermove=move
  surface.onpointerup=end
  for(const [button,name] of [[left,'left'],[right,'right']]){
    button.onpointerdown=e=>{
      e.preventDefault()
      if(slider||key||points.size)return
      button.setPointerCapture(e.pointerId)
      halt();key=name;buttonId=e.pointerId
      if(name==='left')emit('down')
      indicate()
    }
    button.onpointerup=e=>{
      if(key!==name||buttonId!==e.pointerId)return
      key=null;buttonId=null;indicate()
      emit(name==='right'?'right':'up')
    }
    button.onclick=e=>{if(e.detail===0&&!key&&!points.size&&!slider)emit(name==='left'?'tap':'right')}
  }
  if(rail){
    // Only the phone repeats scroll commands. A lost connection can never
    // leave a Mac-side scrolling timer running. Do not catch up after a stall.
    function roll(){
      const active=slider
      if(!active||!active.speed)return
      const now=performance.now()
      const dt=Math.min(36,Math.max(0,now-active.time))
      active.time=now
      active.pixels+=active.speed*dt/1000
      const dy=Math.trunc(active.pixels)
      active.pixels-=dy
      if(dy)emit('scroll',0,dy)
      if(active===slider&&active.speed)active.frame=requestAnimationFrame(roll)
    }
    rail.onpointerdown=e=>{
      e.preventDefault()
      if(key||points.size||slider)return
      halt()
      rail.setPointerCapture(e.pointerId)
      const limit=Math.max(0,(rail.clientHeight-rail.firstElementChild.offsetHeight)/2-4)
      slider={id:e.pointerId,start:e.clientY,startX:e.clientX,at:performance.now(),tap:true,limit,speed:0,pixels:0}
      rail.classList.add('held')
    }
    rail.onpointermove=e=>{
      if(e.pointerId!==slider?.id)return
      const delta=e.clientY-slider.start
      if(Math.abs(delta)>5||Math.abs(e.clientX-slider.startX)>8)slider.tap=false
      const offset=Math.abs(delta)<=5?0:Math.max(-slider.limit,Math.min(slider.limit,delta))
      rail.style.setProperty('--offset',offset+'px')
      const old=slider.speed
      const ratio=Math.min(1,Math.abs(offset)/Math.max(1,slider.limit))
      // Pulling up reveals earlier content. The neutral zone stops without lifting.
      const scale=settings.wheelSpeed??1
      // Keep fine control near center. At full travel, 1x is the original 172 px/s.
      const minimum=32*Math.min(1,scale)
      slider.speed=-Math.sign(offset)*(minimum+(172*scale-minimum)*ratio*ratio)
      if(!offset){
        cancelAnimationFrame(slider.frame)
        slider.pixels=0
      }else if(!old){
        slider.time=performance.now()
        slider.frame=requestAnimationFrame(roll)
      }else if(Math.sign(old)!==Math.sign(slider.speed)){
        slider.time=performance.now();slider.pixels=0
      }
    }
    rail.onpointerup=e=>{
      if(e.pointerId!==slider?.id)return
      const tap=slider.tap&&performance.now()-slider.at<300
      releaseSlider()
      if(tap)onRailTap?.()
    }
    rail.onkeydown=e=>{
      if(!['ArrowUp','ArrowDown'].includes(e.key)||slider||key||points.size)return
      e.preventDefault();halt();emit('scroll',0,e.key==='ArrowUp'?90:-90)
    }
  }
  for(const node of [surface,left,right,rail].filter(Boolean)){
    const cancel=e=>{if(points.has(e.pointerId)||e.pointerId===buttonId||e.pointerId===slider?.id)reset()}
    node.onpointercancel=cancel
    node.onlostpointercapture=cancel
    node.oncontextmenu=e=>e.preventDefault()
  }
  return reset
}
