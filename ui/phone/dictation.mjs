// The Mac file path uses 24 kHz, mono, signed 16-bit PCM. Integrate over each
// output interval, retaining fractional input samples across worklet messages.
export function sampler(rate,send){
  let weight=0,sum=0,used=0,bytes=new Uint8Array(2049)
  bytes[0]=1
  function flush(){
    if(!used)return
    send(bytes.slice(0,1+used))
    used=0
  }
  function push(samples){
    for(const sample of samples){
      let remaining=24000
      while(remaining>0){
        const amount=Math.min(remaining,rate-weight)
        sum+=sample*amount
        weight+=amount
        remaining-=amount
        if(weight>=rate){
          const value=Math.round(Math.max(-1,Math.min(1,sum/rate))*32767)
          bytes[1+used++]=value&255
          bytes[1+used++]=value>>8
          sum=weight=0
          if(used===bytes.length-1)flush()
        }
      }
    }
  }
  return {push,flush}
}

export function dictation(button,label,toggle,text,notice,resetPad,connection){
  const idle=text('按住说话','Hold to talk')
  const setup=text('启用麦克风','Set up mic')
  const messages={
    inserted:text('已插入文字','Text inserted'),copied:text('已复制到 Mac 剪贴板','Copied to Mac clipboard'),
    dispatched:text('已粘贴，请在 Mac 上确认','Check the paste on your Mac'),
    manual:text('请在 Mac 的「语音输入」中复制','Copy from Voice Input on your Mac'),
    busy:text('Mac 正忙，请稍后再试','Mac is busy. Try again shortly.'),
    limit:text('最长录音 60 秒，请分段说','Hold for up to 60 seconds at a time'),
    empty:text('没听清，请再说一次','No speech heard. Try again.'),
    permission:text('请在 Mac 上允许语音识别','Allow Speech Recognition on Mac'),
    unavailable:text('请检查 Mac 的听写语言和离线语音包','Check offline dictation on Mac'),
    cancelled:text('已取消','Cancelled'),failed:text('听写失败，请检查 Mac 上的语音输入','Check Voice Input on Mac'),
    denied:text('请允许此网页使用手机麦克风','Allow microphone access for this site'),
    unsupported:text('请在 Safari 或 Chrome 中打开安全连接','Open the secure link in Safari or Chrome'),
    stopped:text('麦克风已停止，请重新按住','Microphone stopped. Hold to try again.'),
    ready:text('麦克风已允许，请重新按住说话','Microphone allowed. Hold again to talk.')
  }
  // Per paired tab, including reconnects. Enabling only reveals the hold
  // control. Neither pairing nor the toggle may open an audio stream.
  let route='off',press=null,processing=false,muted=false
  toggle.setAttribute('aria-label',text('语音输入','Voice input'))
  function syncToggle(){
    toggle.hidden=route==='off'
    toggle.setAttribute('aria-pressed',String(!muted))
    toggle.title=muted?text('开启麦克风','Enable microphone'):text('关闭麦克风','Disable microphone')
    button.hidden=route!=='off'&&muted
    button.parentElement.toggleAttribute('data-muted',button.hidden)
  }
  toggle.onclick=()=>{
    if(route==='off'||!connection())return
    muted=!muted
    if(muted)abort()
    resetPad()
    syncToggle()
    notice(muted?text('麦克风已关闭','Microphone off'):text('按住下方按钮说话','Hold the button below to speak'),1600)
  }
  function draw(state='',title=route==='off'?setup:idle){
    button.dataset.state=state
    button.setAttribute('aria-pressed',String(!!press))
    button.setAttribute('aria-busy',String(processing))
    label.textContent=title
  }
  function close(session){
    clearTimeout(session.limit)
    clearTimeout(session.warning)
    if(session.context)session.context.onstatechange=null
    session.stream?.getTracks().forEach(track=>track.stop())
    if(session.node?.port)session.node.port.onmessage=null
    if(session.node)session.node.onaudioprocess=null
    session.node?.disconnect()
    session.source?.disconnect()
    session.context?.close().catch(()=>{})
    session.context=session.stream=session.node=session.source=null
  }
  function stop(commit=false,reason){
    const s=press
    if(!s)return
    press=null
    close(s)
    const connected=connection()===s.client
    if(s.started&&connected){
      if(commit&&s.sent>0){
        s.encoder.flush()
        processing=true
        s.client.emit('voiceEnd')
      }else{
        s.client.emit('voiceCancel')
        if(commit)reason='empty'
      }
    }
    if(processing)draw('processing',text('识别中','Working…'))
    else draw()
    if(reason&&connected)notice(messages[reason],2200)
  }
  function abort(){
    if(press)stop(false)
    if(processing)connection()?.emit('voiceCancel')
    processing=false
    draw()
  }
  async function start(e){
    if(route==='off'||muted||e.button!==0||press||processing||!connection())return
    e.preventDefault()
    if(!window.isSecureContext||!navigator.mediaDevices?.getUserMedia)return notice(messages.unsupported,2700)
    resetPad()
    const s={id:e.pointerId,client:connection(),started:false,sent:0}
    press=s
    draw('starting',text('准备中','Starting…'))
    try{
      button.setPointerCapture(s.id)
      // Resume during the gesture so iOS does not suspend the graph during
      // the permission prompt. A late grant must never start a new recording.
      const ctx=s.context=new AudioContext({latencyHint:'interactive'})
      const resume=ctx.resume().catch(()=>{})
      const stream=await navigator.mediaDevices.getUserMedia({audio:{channelCount:1,echoCancellation:true,noiseSuppression:true},video:false})
      if(press!==s){
        stream.getTracks().forEach(t=>t.stop())
        if(!muted&&!press&&!processing&&connection()===s.client)notice(messages.ready,2000)
        return
      }
      s.stream=stream
      const interrupted=()=>{if(press===s)stop(false,'stopped')}
      s.limit=setTimeout(interrupted,10000)
      stream.getAudioTracks()[0].onended=interrupted
      const source=s.source=ctx.createMediaStreamSource(stream)
      const encoder=s.encoder=sampler(ctx.sampleRate,bytes=>{
        s.sent+=bytes.length-1
        if(s.sent<=60*48000)s.client.audio(bytes)
      })
      const push=data=>{if(press===s&&s.started)encoder.push(data)}
      if(ctx.audioWorklet){
        const url=URL.createObjectURL(new Blob([__PHONE_PROCESSOR__],{type:'text/javascript'}))
        try{
          await ctx.audioWorklet.addModule(url)
          if(press!==s)return
          s.node=new AudioWorkletNode(ctx,'nuphy-phone-input')
          s.node.port.onmessage=e=>push(e.data)
        }catch{}finally{URL.revokeObjectURL(url)}
      }
      if(press!==s)return
      if(!s.node){
        s.node=ctx.createScriptProcessor(1024,1,1)
        s.node.onaudioprocess=e=>push(e.inputBuffer.getChannelData(0))
      }
      await resume
      if(press!==s)return
      if(ctx.state!=='running'||!stream.active)return interrupted()
      ctx.onstatechange=()=>{if(ctx.state!=='running')interrupted()}
      const mute=ctx.createGain()
      mute.gain.value=0
      source.connect(s.node).connect(mute).connect(ctx.destination)
      s.started=true
      clearTimeout(s.limit)
      s.warning=setTimeout(()=>{
        if(press===s)notice(text('还可录 10 秒，松开即可输入','10 seconds left. Release to type.'),2500)
      },50000)
      s.limit=setTimeout(()=>{
        if(press!==s)return
        close(s)
        s.encoder.flush()
        if(press!==s)return
        s.client.emit('voiceHold')
        draw('held',text('松开输入','Release'))
        notice(text('已录满 60 秒，请松开输入','60 seconds recorded. Release to type.'),3500)
      },60000)
      draw('recording',text('松开输入','Release'))
      s.client.emit('voiceStart')
    }catch(error){
      if(press===s)stop(false,error.name==='NotAllowedError'?'denied':'stopped')
      else if(error.name==='NotAllowedError'&&!muted&&!press&&!processing&&connection()===s.client)notice(messages.denied,2200)
    }
  }
  // An HTTP tab can ask the paired Mac to show setup. Never try to record
  // there, even on localhost where the test browser reports a secure context.
  button.addEventListener('click',()=>{
    if(route!=='off'||!connection())return
    resetPad()
    connection()?.emit('requestVoice')
    notice(text('请在 Mac「手机触控板」打开麦克风，再扫码连接。','On your Mac, turn on Mic in Phone Trackpad, then scan the new code.'),5500)
  })
  button.addEventListener('pointerdown',start)
  button.addEventListener('contextmenu',e=>e.preventDefault())
  for(const type of ['pointerup','pointercancel','lostpointercapture']){
    button.addEventListener(type,e=>{if(press?.id===e.pointerId)stop(type==='pointerup')})
  }
  return {
    abort,holding:()=>!!press,
    configure(mode){
      abort()
      route=mode==='api'||mode==='local'?mode:'off'
      syncToggle()
      button.dataset.route=route
      button.title=route==='off'?text('在 Mac 上启用手机麦克风','Set up the phone microphone on your Mac'):text('语音输入 · 按住说话，松开输入','Voice Input · Hold to speak, release to insert')
      draw()
    },
    receive(code){
      if(code==='recording'||code==='processing')return
      if(press){const s=press;press=null;close(s)}
      processing=false
      draw()
      if(messages[code])notice(messages[code],code==='inserted'?1400:2500)
    }
  }
}
