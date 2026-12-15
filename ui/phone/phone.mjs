import {chacha20poly1305} from '@noble/ciphers/chacha.js'
import {hexToBytes} from '@noble/ciphers/utils.js'
import {dictation} from './dictation.mjs'
import {gestures} from './gestures.mjs'

const $=id=>document.getElementById(id)
const en=!navigator.language.startsWith('zh')
const text=(zh,eng)=>en?eng:zh
if(en){
  document.documentElement.lang='en'
  document.title='NuPhy Lab · Trackpad'
  for(const [id,label] of Object.entries({exit:'Disconnect',connected:'Connected',title:'Connecting to Mac',
    detail:'Keep this page open.',left:'Left',right:'Right',drag:'Lift to drop',speedLabel:'Pointer speed',
    wheelLabel:'Scroll speed',scrollLabel:'Natural two-finger scrolling'}))$(id).textContent=label
  $('toggle').setAttribute('aria-label','Trackpad settings')
  $('rail').setAttribute('aria-label','Drag up or down and hold to scroll. Release to stop.')
  $('hint').innerHTML='Tap to click · Hold to drag<br>Two fingers to scroll or pinch<br>Three to switch spaces or view windows'
}
const settings={speed:1,wheelSpeed:3,natural:true}
function setRate(input,readout){
  const value=Number($(input).value)
  settings[input]=value
  $(readout).textContent=value+'×'
  $(input).setAttribute('aria-valuetext',value+'×')
}
$('speed').oninput=()=>setRate('speed','speedValue')
$('wheelSpeed').oninput=()=>setRate('wheelSpeed','wheelValue')
$('wheelSpeed').onchange=()=>{
  setRate('wheelSpeed','wheelValue')
  if(active)client?.emit('wheelSpeed',settings.wheelSpeed)
}
$('speed').oninput()
$('wheelSpeed').oninput()
$('natural').onchange=()=>{settings.natural=$('natural').checked}
$('toggle').onclick=()=>{
  reset()
  $('setting').hidden=!$('setting').hidden
  $('toggle').setAttribute('aria-expanded',String(!$('setting').hidden))
}
const fragment=/^#([0-9]{1,5})\.([0-9a-f]{64})$/.exec(location.hash)
history.replaceState(null,'',location.pathname)
const endpoint=fragment?(location.protocol==='https:'?'wss://':'ws://')+location.hostname+':'+fragment[1]+'/':null
let key=fragment?hexToBytes(fragment[2]):null
if(fragment)fragment[2]=''
let client=null, active=false, approved=false, until=0, retry=null
const feedback={
  zoomIn:text('放大','Zoom in'),zoomOut:text('缩小','Zoom out'),
  nextSpace:text('下一桌面','Next space'),previousSpace:text('上一桌面','Previous space'),
  missionControl:text('所有窗口','Mission Control'),appWindows:text('当前应用窗口','App windows')
}
let receiptTimer
function clearReceipt(){
  clearTimeout(receiptTimer)
  delete $('pad').dataset.receipt
  $('feedback').textContent=''
}
function notice(message,duration=850){
  clearReceipt()
  $('feedback').textContent=message
  $('pad').dataset.receipt='true'
  receiptTimer=setTimeout(clearReceipt,duration)
}
function showReceipt(op){
  if(active&&Object.hasOwn(feedback,op))notice(text('Mac 已收到 · ','Mac received · ')+feedback[op])
}
const resetPad=gestures($('pad'),$('left'),$('right'),(op,x=0,y=0)=>{
  if(active&&!mic.holding()) client?.emit(op,x,y)
},settings,$('rail'),railTap)
const mic=dictation($('voice'),$('voiceLabel'),$('micToggle'),text,notice,resetPad,()=>active?client:null)
const reset=()=>{mic.abort();resetPad()}
$('desk').addEventListener('pointerdown',e=>{
  if(mic.holding()&&!$('voice').contains(e.target))e.stopPropagation()
},true)

// Keep a full-viewport layout even where web content cannot hide browser chrome.
const root=document.documentElement
const nativeFull=()=>document.fullscreenElement||document.webkitFullscreenElement
const idleRail=$('rail').getAttribute('aria-label')
const exitTip=text('双击右侧滚轮退出全屏','Double-tap the wheel to exit full screen')
$('full').title=text('全屏','Full screen')
$('full').setAttribute('aria-label',$('full').title)
let lastTap=-Infinity
function setFull(enabled){
  reset()
  clearReceipt()
  lastTap=-Infinity
  root.toggleAttribute('data-full',enabled)
  $('setting').hidden=true
  $('toggle').setAttribute('aria-expanded','false')
  $('rail').setAttribute('aria-label',enabled?idleRail+' · '+exitTip:idleRail)
  if(enabled)notice(exitTip,2200)
}
function leaveFull(){
  if(!root.hasAttribute('data-full'))return
  setFull(false)
  if(nativeFull()===root){
    try{
      const close=document.exitFullscreen||document.webkitExitFullscreen
      close?.call(document)?.catch(()=>{})
    }catch{}
  }
}
function railTap(){
  if(!root.hasAttribute('data-full'))return
  const now=performance.now()
  if(now-lastTap<420)return leaveFull()
  lastTap=now
  notice(exitTip,1500)
}
$('full').onclick=()=>{
  if(!active)return
  setFull(true)
  const request=root.requestFullscreen||root.webkitRequestFullscreen
  // Call synchronously in the tap handler. Denial still leaves pad-only mode.
  try{request?.call(root)?.catch(()=>{})}catch{}
}
function syncFull(){
  if(nativeFull()===root){
    if(!root.hasAttribute('data-full')){
      try{(document.exitFullscreen||document.webkitExitFullscreen)?.call(document)?.catch(()=>{})}catch{}
    }
  }else if(root.hasAttribute('data-full'))setFull(false)
}
for(const ev of ['fullscreenchange','webkitfullscreenchange'])document.addEventListener(ev,syncFull)
document.addEventListener('keydown',e=>{if(e.key==='Escape')leaveFull()})
$('rail').onclick=e=>{if(e.detail===0)leaveFull()}
// Safari can otherwise magnify the phone page instead of the Mac document.
for(const event of ['gesturestart','gesturechange','gestureend','touchmove']){
  $('desk').addEventListener(event,e=>{if(e.cancelable)e.preventDefault()},{passive:false})
}
window.addEventListener('orientationchange',reset)
window.addEventListener('resize',reset)

function display(title='',detail='',code=''){
  if(!active)leaveFull()
  clearReceipt()
  $('wait').hidden=active
  $('desk').hidden=$('controls').hidden=$('connected').hidden=!active
  $('exit').hidden=!active&&!code
  $('setting').hidden=true
  $('toggle').setAttribute('aria-expanded','false')
  $('title').textContent=title
  $('detail').textContent=detail
  $('match').textContent=code
}
function forget(voiceSetup=false){
  clearTimeout(retry)
  key?.fill(0);key=null;approved=false
  active=false;reset()
  if(voiceSetup)display(text('在 Mac 上继续','Continue on your Mac'),text('请在「手机触控板」完成设置，再扫描带麦克风的新二维码。','Finish setting up the microphone in Phone Trackpad, then scan the new QR code.'))
  else display(text('连接已结束','Disconnected'),text('在 Mac 上打开「手机触控板」，重新扫码连接。','Scan a new code in Phone Trackpad on your Mac.'))
}
function nonce(seed,i){
  const buffer=seed.slice()
  const view=new DataView(buffer.buffer)
  view.setUint32(8,view.getUint32(8,true)^i,true)
  return buffer
}
function connect(){
  clearTimeout(retry)
  if(!key||!endpoint||performance.now()>until)return forget()
  if(document.hidden)return
  const channelKey=key.slice()
  let ws
  try{ ws=new WebSocket(endpoint,'nuphy-pad-v1') }catch{return forget()}
  ws.binaryType='arraybuffer'
  let challenge,tx=0,rx=0,lastPong=performance.now()
  function finish(permanent=false,voiceSetup=false){
    if(client?.ws!==ws)return
    client=null;active=false;reset();channelKey.fill(0)
    clearInterval(timer);ws.close()
    if(permanent||!approved)return forget(voiceSetup)
    display(text('正在重新连接','Reconnecting'),text('手势已暂停，请回到同一 Wi-Fi。','Gestures paused. Rejoin the same Wi-Fi.'))
    if(performance.now()<until)retry=setTimeout(connect,1050)
    else forget()
  }
  function send(packet,pcm=false){
    if(ws.readyState!==1||!challenge)return
    if(ws.bufferedAmount>(pcm||mic.holding()||packet[0]==='voiceEnd'||packet[0]==='voiceCancel'?48000:3072))return finish()
    try{
      const aead=chacha20poly1305(channelKey,nonce(challenge,++tx))
      ws.send(aead.encrypt(pcm?packet:new TextEncoder().encode(JSON.stringify(packet))))
    }catch{finish()}
  }
  function emit(op,x=0,y=0){
    const clamp=n=>Math.round(Math.min(600,Math.max(-600,n))*100)/100
    send([op,Math.round(performance.now()),clamp(x),clamp(y)])
  }
  client={ws,emit,finish,audio:bytes=>send(bytes,true)}
  ws.onmessage=e=>{
    if(client?.ws!==ws)return
    try{
      const data=new Uint8Array(e.data)
      if(!challenge){
        if(data.length!==12)return finish(true)
        challenge=data
        const ua=navigator.userAgent
        send(['hello',/iPhone/.test(ua)?'iPhone':/iPad/.test(ua)||(/Macintosh/.test(ua)&&navigator.maxTouchPoints>1)?'iPad':/Android/.test(ua)?'Android':'Browser'])
        return
      }
      const packed=chacha20poly1305(channelKey,nonce(challenge,0x80000000+(++rx))).decrypt(data)
      const [type,value,wheel,route]=JSON.parse(new TextDecoder().decode(packed))
      if(type==='match'){
        display(text('核对配对码','Check the code'),text('两边数字一致时，在 Mac 上点「允许」。','If the codes match, click Allow on your Mac.'),value)
      }else if(type==='ready'){
        key.fill(0);key=hexToBytes(value)
        $('wheelSpeed').value=wheel??'3'
        $('wheelSpeed').oninput()
        mic.configure(route)
        approved=true;active=true;display()
        emit('ping')
      }else if(type==='voice')mic.receive(value)
      else if(type==='stop')return finish(true,value==='voiceSetup')
      else if(type==='received')showReceipt(value)
      else if(type!=='pong')return finish(true)
      lastPong=performance.now()
      if(approved)until=lastPong+23000
    }catch{finish(true)}
  }
  ws.onclose=()=>finish()
  const timer=setInterval(()=>{
    if(performance.now()-lastPong>3000)return finish()
    if(challenge) emit('ping')
  },600)
}
$('exit').onclick=()=>{client?.emit('bye');client?.finish(true)}
function pause(){
  if(!client)return
  reset()
  client?.finish()
}
window.addEventListener('pagehide',pause)
window.addEventListener('blur',reset)
document.addEventListener('visibilitychange',()=>{
  if(document.hidden)pause()
  else if(!client&&key)connect()
})
until=performance.now()+6000
connect()
