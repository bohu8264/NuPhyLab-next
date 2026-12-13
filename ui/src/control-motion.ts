// Liquid Glass UI Switch / RangeSlider (MIT) adapted to Lab's native inputs.
// Only the moving thumb is drawn. Never proxy a range event: min, step, undo,
// commit-on-release, VoiceOver and keyboard control stay with the real input.
import { clamp, getGlassEngine, stepSpring, surfaceColorOf, type GlassView } from './third-party/liquid-glass/engine'
import { drawTrack, pressedLens, scaleOptics, sliderOptics } from './third-party/liquid-glass/control-optics'
import { enabled, trackDrag } from './control-gestures'

const SWITCH = 'button[role=switch],button.ml-toggle'
const CONTROL = SWITCH + ',input[type=range]'
const simple = window.matchMedia('(prefers-reduced-motion:reduce),(prefers-reduced-transparency:reduce),(prefers-contrast:more),(forced-colors:active)')
type Control = HTMLInputElement | HTMLButtonElement
const read = (el: Control) => el instanceof HTMLInputElement ?
  clamp((el.valueAsNumber - Number(el.min || 0)) / (Number(el.max || 100) - Number(el.min || 0) || 1)) :
  Number(el.matches('[aria-checked=true],[aria-pressed=true]'))
const pressSpring = { omega:16, zeta:.6 }
const slideSpring = { omega:30, zeta:1 }
const switchSpring = { omega:15, zeta:.7 }
const handSpring = { omega:40, zeta:1 }

function motion(el: Control, from: number, onStop: () => void) {
  const engine = simple.matches ? null : getGlassEngine()
  if (!engine) return
  const range = el instanceof HTMLInputElement
  const track = el.querySelector<HTMLElement>('.ml-switch') ?? el
  const style = getComputedStyle(track)
  const trackHeight = range ? 6 : track.offsetHeight
  const restWidth = parseFloat(style.getPropertyValue('--knob-width'))
  if (!restWidth || !trackHeight) return
  const unit = range ? 16 / 68 : trackHeight / 60
  const rest = { w:restWidth / unit, h:range ? 68 : (trackHeight - 4) / unit }
  const held = range ? { w:245, h:120 } : { w:rest.w * 1.55, h:rest.h * 1.55 }
  const optics = range ? sliderOptics : { ...scaleOptics(sliderOptics, held.h / 120), refraction:26 }
  const surface = engine.resolveColor(surfaceColorOf(track.parentElement))
  const pos = { x:from, v:0 }, press = { x:0,v:0 }
  let heldDown = false, drag: number | null = null, stretch = 0, stopped = false
  const canvas = document.createElement('canvas')
  canvas.className = 'lab-control-lens'
  canvas.setAttribute('aria-hidden','true')
  const ctx = canvas.getContext('2d')
  if (!ctx) return
  // Fixed coordinates avoid clipping in scrolling panels. The overlay never
  // takes focus or receives events, and exists only while the spring moves.
  document.body.append(canvas)
  function stop() {
    if (stopped) return
    stopped = true
    engine?.remove(view)
    canvas.remove()
    delete track.dataset.glassThumb
    track.style.removeProperty('--switch-drag')
    onStop()
  }
  const view: GlassView = {
    canvas,ctx,visible:true,dirty:true,pull:false,
    step(dt,reduced) {
      if (stopped) return false
      if (reduced || !track.isConnected || track.closest('[inert],[hidden]') || !track.getClientRects().length) {
        stop()
        return false
      }
      const target = drag ?? read(el)
      const moving = stepSpring(pos,target,range ? slideSpring : drag !== null ? handSpring : switchSpring,dt)
      const open = heldDown || (!range && Math.abs(pos.x - target) > .08)
      const pressing = stepSpring(press, open ? 1 : 0,pressSpring,dt)
      if (range) {
        const velocity = pos.v * track.offsetWidth / unit
        stretch += (clamp(velocity * 9e-5,-.04,.04) - stretch) * Math.min(1, dt * 18)
      } else {
        const p = clamp(pos.x)
        track.style.setProperty('--switch-drag','rgb('+[207,207,212].map(x=>Math.round(x*(1-p))).join(',')+')')
      }
      const running = moving || pressing || Math.abs(stretch) > 1e-4
      if (!running && !heldDown) stop()
      return running
    },
    lens() {
      if (stopped) return null
      const b = track.getBoundingClientRect()
      const p = clamp(press.x), fraction = clamp(pos.x)
      const size = pressedLens(press.x, rest, held, 1, optics)
      const hx = size.hx * unit * (1 + Math.abs(stretch))
      const hy = size.hy * unit * (1 - Math.abs(stretch) * .45)
      const pad = range ? 0 : 2
      const x = pad + restWidth / 2 + (b.width - 2 * pad - restWidth) * fraction - stretch * 60 * unit
      const y = b.top + b.height / 2
      const fill = range ? style.getPropertyValue('--range-ink').trim() || '#1d1d1f' : '#000'
      const margin = 26
      return {
        left:b.left-margin, top:y-margin, width:b.width+margin*2, height:margin*2+16,
        unit,cx:margin+x,cy:margin,hx,hy,radius:999,bodyX:0,
        bevel:size.bevel,shadow:size.shadowOpacity,shadowSoftness:size.shadowSoftness,
        shadowOffset:size.shadowOffset,strength:p,color:[1,1,1],surface:[surface[0],surface[1],surface[2]],
        edgeClear:0,cursorLight:true,pointerLight:true,screenX:b.left+x,screenY:y,
        refraction:{
          paint(back){
            drawTrack(back,{x:margin,y:margin,length:b.width,height:trackHeight,
              fillEnd:margin+b.width*(range ? fraction : 1),track:range?'#dedede':'#cfcfd4',
              accent:fill,fillOpacity:range?1:fraction})
          },
          refract:size.refract,magnify:size.mag,dispersion:size.disp,
          blurCenter:size.blurCenter,blurEdge:size.blurEdge,frost:size.frost
        },
        outline:{color:[0,0,0],alpha:.11,width:.6}
      }
    },
    drawn(){ if (!stopped && !('glassThumb' in track.dataset)) track.dataset.glassThumb='' },
    lost:stop
  }
  engine.add(view)
  return {
    stop,
    set(down:boolean, position:number|null=null) {
      if (stopped) return
      heldDown=down
      drag=position
      view.dirty=true
      engine.wake()
    },
    wake(){ if (!stopped) {view.dirty=true;engine.wake()} }
  }
}

export function installControlMotion() {
  const views = new Map<Control, NonNullable<ReturnType<typeof motion>>>()
  function animate(el:Control, initial=read(el)) {
    if (!views.has(el)) {
      const next = motion(el,initial,()=>views.delete(el))
      if (next) views.set(el,next)
    }
    return views.get(el)
  }
  // Values can arrive later than a click (permission sheets, USB or save
  // confirmation), or via a shortcut. Only animate the confirmed change.
  const state = new MutationObserver(changes => {
    for (const {target,oldValue} of changes) {
      if (!(target instanceof HTMLButtonElement) || !target.matches(SWITCH) ||
          oldValue === null || !target.isConnected || !target.getClientRects().length) continue
      animate(target,Number(oldValue==='true'))?.wake()
    }
  })
  state.observe(document.body,{subtree:true,attributeOldValue:true,attributeFilter:['aria-checked','aria-pressed']})
  let cancel: (()=>void) | undefined
  function start(e:PointerEvent) {
    if (e.button!==0 || !e.isPrimary || cancel || !(e.target instanceof Element)) return
    const el=e.target.closest<Control>(CONTROL)
    if (!el || el.matches(':disabled,[aria-disabled=true]') || el.closest('[inert]')) return
    if (el instanceof HTMLInputElement) {
      const view=animate(el)
      if (!view) return
      view.set(true)
      const end=()=>{
        window.removeEventListener('pointerup',up,true)
        window.removeEventListener('pointercancel',up,true)
        window.removeEventListener('blur',end)
        view.set(false)
        cancel=undefined
      }
      const up=(event:PointerEvent)=>{ if(event.pointerId===e.pointerId)end() }
      window.addEventListener('pointerup',up,true)
      window.addEventListener('pointercancel',up,true)
      window.addEventListener('blur',end)
      cancel=end
      return
    }
    const track=el.querySelector<HTMLElement>('.ml-switch') ?? el
    if (track!==el && !track.contains(e.target)) return
    const before=read(el)
    const width=track.offsetWidth - parseFloat(getComputedStyle(track).getPropertyValue('--knob-width')) - 4
    const at=(event:PointerEvent)=>clamp(before+(event.clientX-e.clientX)/Math.max(width,1))
    const trail=[e]
    const view=animate(el)
    view?.set(true)
    cancel=trackDrag({track:el,origin:el,down:e,move(event) {
      trail.push(event)
      while (trail.length>2 && event.timeStamp-trail[0].timeStamp>80) trail.shift()
      if (view) view.set(true,at(event))
      else track.style.setProperty('--knob-drag', (width*at(event))+'px')
    },end(event,moved) {
      cancel=undefined
      track.style.removeProperty('--knob-drag')
      view?.set(false)
      if (!event || !moved || !enabled(el) || before!==read(el)) return
      const b=track.getBoundingClientRect()
      if (event.clientY < b.top-16 || event.clientY > b.bottom+16 || Math.abs(event.clientX-e.clientX)<3) return
      const ms=event.timeStamp-trail[0].timeStamp
      const speed=ms>0 && ms<=160 ? (event.clientX-trail[0].clientX)/ms : 0
      const next=Math.abs(speed)>=.11 ? speed>0 : at(event)>.5
      if (next!==Boolean(before)) el.click()
    }})
  }
  const input=(e:Event)=>{
    if (e.target instanceof HTMLInputElement && e.target.type==='range') views.get(e.target)?.wake()
  }
  const key=(e:KeyboardEvent)=>{
    const el=e.target
    if(el instanceof HTMLInputElement && el.type==='range' && /^(Arrow(Left|Right|Up|Down)|Home|End|PageUp|PageDown)$/.test(e.key))
      animate(el)?.wake()
  }
  const stop=()=>{ cancel?.(); for (const view of views.values()) view.stop() }
  const sync=()=>{for(const view of views.values())view.wake()}
  document.addEventListener('pointerdown',start,true)
  document.addEventListener('input',input,true)
  document.addEventListener('keydown',key,true)
  document.addEventListener('visibilitychange',stop)
  document.addEventListener('scroll',sync,true)
  window.addEventListener('resize',sync)
  simple.addEventListener('change',stop)
  return ()=>{
    stop()
    state.disconnect()
    document.removeEventListener('pointerdown',start,true)
    document.removeEventListener('input',input,true)
    document.removeEventListener('keydown',key,true)
    document.removeEventListener('visibilitychange',stop)
    document.removeEventListener('scroll',sync,true)
    window.removeEventListener('resize',sync)
    simple.removeEventListener('change',stop)
  }
}
