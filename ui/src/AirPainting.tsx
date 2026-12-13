import {useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState} from 'react';
import {Camera, FolderOpen, Play, Save, Square} from 'lucide-react';
import {AirPaintTrace, airPaintAnimation, airPaintCanvas, airPaintFrame, type AirBrush} from '../../shared/air-paint.mjs';
import type {KeyboardModel} from '../../shared/layout.mjs';
import {renderAnimation} from '../../shared/render-animation.mjs';
import {Keyboard} from './Keyboard';
import {Button, Modal, Switch} from './primitives';
import {sendAirPaintFrame} from './api';
import {t, useLanguage} from './i18n';
import type {Command, Scene} from './types';
import './air-paint.css';

type Clip = {id:string; trace:AirPaintTrace;duration:number};
export type AirDrawing = {clip?:Clip; brush:AirBrush; color:string; savedKey?:string};
type Props = {model:KeyboardModel; available:boolean; session?:string; value:AirDrawing;
  change:React.Dispatch<React.SetStateAction<AirDrawing>>; command:Command;
  play:(scene:Scene,session:string)=>Promise<void>; library:()=>void};
type Source = 'camera'|'pointer';
type Recording = {id:string; source:Source; trace:AirPaintTrace; started:number|null; ready:number|null; lift:boolean; anchor?:{x:number;y:number}; lastSeen:number};
type CameraSample = {id:string;kind:string;x?:number;y?:number;observedMs?:number};
type Bridge = {postMessage:(body:{op:string;id?:string})=>Promise<unknown>};
const bridge = () => (window as Window & {webkit?:{messageHandlers?:{airPaint?:Bridge}}}).webkit?.messageHandlers?.airPaint;
const errors:Record<string,string> = {
  denied:'请在系统设置的「隐私与安全性 → 摄像头」中允许 NuPhy Lab。',
  noCamera:'没有找到可用的摄像头。可连接摄像头重试，或选择鼠标试画。',
  unavailable:'摄像头暂时不可用，请检查连接后重试。',
  interrupted:'光绘已停止。', overload:'Mac 温度过高，摄像头已停止。降温后可重新开启。',
  noHand:'没有检测到指尖。请抬起一只手，将食指放在镜头中再试。',
  inactive:'请回到 NuPhy Lab 窗口后重新开始。'
};

export function AirPainting({model,available,session,value,change,command,play,library}:Props) {
  useLanguage();
  const [source,setSource] = useState<Source>('camera');
  const [phase,setPhase] = useState<'idle'|'opening'|'waiting'|'drawing'>('idle');
  const [issue,setIssue] = useState('');
  const [time,setTime] = useState(0);
  const [preview,setPreview] = useState(false);
  const [syncSession,setSyncSession] = useState<string|null>(null);
  const [syncing,setSyncing] = useState(false);
  const [syncIssue,setSyncIssue] = useState('');
  const syncTail = useRef(Promise.resolve());
  const latestColors = useRef<string[]>([]);
  useEffect(()=>{
    if(!available || !session || syncSession !== session) {
      setSyncSession(null);
      setSyncing(false);
    }
  },[available,session,syncSession]);
  const [name,setName] = useState<string|null>(null);
  const [busy,setBusy] = useState<'play'|'save'|null>(null);
  const writeLock = useRef(false);
  const saveID = useRef('');
  const active = useRef<Recording|null>(null);
  const mounted = useRef(false);
  const canvas = useMemo(()=>airPaintCanvas(model),[model]);
  const compiled = useMemo(()=>value.clip ? airPaintAnimation(canvas,value.clip.trace,value.clip.duration,value.color,value.brush) : null,
    [canvas,value.clip,value.color,value.brush]);
  const signature = [value.clip?.id,model,value.brush,value.color].join('/');
  const stop = useCallback((reason='',show=true)=>{
    const run=active.current;
    if (!run) return;
    active.current=null;
    if (run.source==='camera') void bridge()?.postMessage({op:'stop',id:run.id}).catch(()=>{});
    if (run.trace.first) {
      const duration=run.started===null?run.trace.duration:Math.max(run.trace.duration,performance.now()-run.started);
      change(previous=>({...previous,clip:{id:run.id,trace:run.trace,duration},savedKey:undefined}));
    }
    if (show && mounted.current) {
      setPhase('idle');setTime(0);setPreview(false);setIssue(reason || (!run.trace.first && run.source==='camera' ? 'noHand' : ''));
    }
  },[change]);
  const point = useCallback((x?:number,y?:number)=>{
    const run=active.current;
    if (!run) return;
    const now=performance.now();
    if (x===undefined || y===undefined || !Number.isFinite(x) || !Number.isFinite(y) || x<0 || x>1 || y<0 || y>1) {
      run.lift=true;run.anchor=undefined;return;
    }
    const gap=now-run.lastSeen>180;
    run.lastSeen=now;
    if(run.source==='camera'){
      // An uncovered lens or a hand resting near the edge is not a brush stroke.
      if(!run.anchor || gap) {run.anchor={x,y};run.lift=true;return;}
      if(Math.hypot(x-run.anchor.x,y-run.anchor.y)<0.012) return;
      run.anchor={x,y};
    }
    if(run.started===null){run.started=now;setPhase('drawing');}
    const elapsed=now-run.started;
    const previous=run.trace.recent.at(-1);
    if(previous && elapsed-previous.t<26 && !run.lift) return;
    const lift=run.lift || !previous || gap || Math.hypot(x-previous.x,y-previous.y)>.40;
    if(previous && elapsed-previous.t<16) return;
    run.trace.add({x,y,t:elapsed,lift});run.lift=false;
  },[]);

  useEffect(()=>{
    mounted.current=true;
    function sample(event:Event) {
      const s=(event as CustomEvent<CameraSample>).detail, run=active.current;
      if(!run || run.source!=='camera' || !s || s.id!==run.id) return;
      if(s.kind==='ready'||s.kind==='point'){
        if(run.ready===null){run.ready=performance.now();setPhase('waiting');}
        if(s.kind==='point') {
          if(s.observedMs!==undefined && Date.now()-s.observedMs>200) point();
          else point(s.x,s.y);
        }
      } else if(Object.hasOwn(errors,s.kind)) stop(s.kind);
    }
    const lost=()=>{if(document.hidden){stop('interrupted');setPreview(false);}};
    const exit=()=>stop('interrupted');
    window.addEventListener('nuphylab:air-paint',sample);
    window.addEventListener('pagehide',exit);
    window.addEventListener('nuphylab:air-paint-interrupt',exit);
    window.addEventListener('nuphylab:shutdown',exit);
    document.addEventListener('visibilitychange',lost);
    return ()=>{
      mounted.current=false;stop('',false);
      window.removeEventListener('nuphylab:air-paint',sample);
      window.removeEventListener('pagehide',exit);
      window.removeEventListener('nuphylab:air-paint-interrupt',exit);
      window.removeEventListener('nuphylab:shutdown',exit);
      document.removeEventListener('visibilitychange',lost);
    };
  },[point,stop]);
  useEffect(()=>{if(!available) stop('interrupted');},[available,stop]);
  useEffect(()=>{
    if(phase==='idle') return;
    const interval=window.setInterval(()=>{
      const run=active.current;if(!run)return;
      const now=performance.now();
      if(run.started!==null) {
        const elapsed=now-run.started;
        setTime(elapsed);
      }
    },40);
    return ()=>clearInterval(interval);
  },[phase,stop]);
  useEffect(()=>{
    if(!preview || !compiled) return;
    const start=performance.now();
    const total=compiled.animation.frames.reduce((n,f)=>n+f.duration,0);
    const clock=window.setInterval(()=>{
      const elapsed=performance.now()-start;
      if(elapsed>=total){setPreview(false);setTime(0);}else setTime(elapsed);
    },40);
    return ()=>clearInterval(clock);
  },[preview,compiled]);

  function begin(){
    if(!available||active.current||writeLock.current)return;
    setIssue('');setPreview(false);setTime(0);
    const id=crypto.randomUUID();
    active.current={id,source,trace:new AirPaintTrace(),started:null,ready:source==='pointer'?performance.now():null,lift:true,lastSeen:0};
    if(source==='pointer'){setPhase('waiting');return;}
    const host=bridge();
    if(!host){stop('unavailable');return;}
    setPhase('opening');
    void host.postMessage({op:'start',id}).then(ok=>{if(!ok && active.current?.id===id)stop('inactive');})
      .catch(()=>{if(active.current?.id===id)stop('unavailable');});
  }
  async function output(action:'play'|'save'){
    if(!compiled||!available||!value.clip||active.current||writeLock.current)return;
    if(action==='save'&&!name?.trim() || action==='play'&&!session)return;
    writeLock.current=true;setBusy(action);setIssue('');
    const scene:Scene={...compiled,modelId:model,name:name?.trim()||t('空中光绘')};
    try{
      if(action==='play' && session) await play(scene,session);
      else if(action==='save'){
        await command({op:'saveScene',scene:{...scene,id:saveID.current}},{silent:true});
        change(old=>({...old,savedKey:signature}));
        if(mounted.current)setName(null);
      }
    }catch(error){if(mounted.current)setIssue(error instanceof Error?error.message:String(error));}
    finally{writeLock.current=false;if(mounted.current)setBusy(null);}
  }
  const drawing=phase!=='idle';
  const colors=drawing ? airPaintFrame(canvas,active.current?.trace.recent??[],time,value.color,value.brush)
    : preview && compiled ? renderAnimation(compiled.colors,compiled.animation,time,canvas.keys)
    : canvas.off;
  useLayoutEffect(()=>{latestColors.current=colors;},[colors]);
  // Each lease is tied to a particular recording, board and attachment. Serialize begin/end
  // across rapid toggles, and allow at most one in-flight frame. Slow USB takes the newest frame.
  const syncRun=(phase==='drawing'||phase==='waiting') && available && session && syncSession===session
    ? active.current?.id : undefined;
  useEffect(()=>{
    if(!syncRun || !session) return;
    const scope={id:crypto.randomUUID(),connectionSessionId:session,modelId:model};
    const requestedAt=Date.now();
    let closed=false, acquired=false, timer:ReturnType<typeof setTimeout>|undefined;
    let previous='', lastSend=0;
    function queue(job:()=>Promise<void>){
      syncTail.current=syncTail.current.then(job,job).catch(()=>{});
    }
    function failed(){
      if(!closed && mounted.current) {
        setSyncIssue('键盘同步已停止，光绘可以继续。');
        setSyncSession(null);
        setSyncing(false);
      }
    }
    function pump(){
      queue(async()=>{
        if(closed || active.current?.id!==syncRun) return;
        const frame=latestColors.current, stamp=frame.join(''), now=performance.now();
        try {
          if(stamp!==previous || now-lastSend>=350){
            const result=await sendAirPaintFrame({...scope,action:'frame',...(stamp!==previous?{colors:frame}:{})});
            if(!result.active){failed();return;}
            previous=stamp;lastSend=now;
          }
          if(!closed)timer=setTimeout(pump,32);
        } catch {failed();}
      });
    }
    queue(async()=>{
      if(closed) return;
      // End even after a lost reply: the service may have already acquired the output.
      acquired=true;
      try {
        const result=await sendAirPaintFrame({...scope,action:'begin',requestedAt});
        if(!result.active){failed();return;}
        if(!closed){setSyncing(true);pump();}
      } catch {failed();}
    });
    return ()=>{
      closed=true;clearTimeout(timer);
      if(mounted.current)setSyncing(false);
      queue(async()=>{if(acquired)await sendAirPaintFrame({...scope,action:'end'});});
    };
  },[syncRun,session,model]);
  const status=phase==='opening'?'正在打开摄像头…':phase==='waiting'?(source==='camera'?'抬起食指，在镜头前移动即可开始。':'将鼠标移入键盘画板开始。')
    :phase==='drawing'?'正在记录光迹':preview?'正在预览':value.clip?'光绘已就绪':source==='camera'?'移动食指，在键盘上绘制光迹。':'开始后，在键盘上移动鼠标试画。';
  return <section className="air-paint" aria-label={t('空中光绘')}>
    <div className="air-paint-toolbar"><div className="air-paint-options">
      <label>{t('输入方式')} <select value={source} disabled={drawing||!!busy} onChange={e=>{setSource(e.target.value as Source);setIssue('');}}>
        <option value="camera">{t('摄像头')}</option><option value="pointer">{t('鼠标试画')}</option></select></label>
      <label>{t('笔触')} <select value={value.brush} disabled={drawing||!!busy} onChange={e=>{setPreview(false);change({...value,brush:e.target.value as AirBrush});}}>
        <option value="comet">{t('彗星拖尾')}</option><option value="ripple">{t('指尖涟漪')}</option></select></label>
      <label className="air-paint-color">{t('颜色')} <input aria-label={t('光绘颜色')} type="color" value={value.color} disabled={drawing||!!busy}
        onChange={e=>{setPreview(false);change({...value,color:e.target.value});}}/></label>
      <Switch label="实时同步到键盘" checked={!!session && syncSession===session}
        disabled={!session||!available||!!busy} onChange={on=>{setSyncIssue('');setSyncSession(on && session ? session : null);}}/></div>
      <Button glass="action" kind="primary" icon={drawing?<Square size={14}/>:<Camera size={15}/>} disabled={!available||!!busy}
        onClick={()=>drawing?stop():begin()}>{t(drawing?'结束录制':'开始光绘')}</Button></div>
    <div className="air-paint-surface" onPointerMove={e=>{
      if(active.current?.source!=='pointer')return;
      const rect=e.currentTarget.getBoundingClientRect();
      point((e.clientX-rect.left)/rect.width,(e.clientY-rect.top)/rect.height);
    }} onPointerLeave={()=>{if(active.current?.source==='pointer')point();}}>
      <Keyboard layout={canvas.keys} modelId={model} colors={colors} lightPreview lightPreviewPeak={255}/>
    </div>
    <div className="air-paint-state"><span role="status">{t(status)}{phase==='drawing'?' · '+Math.floor(time/60000)+':'+String(Math.floor(time/1000)%60).padStart(2,'0'):''}</span>
      {value.clip&&!drawing&&<small>{t('回放保留画笔移动和停顿的节奏。')}</small>}</div>
    {(syncIssue||syncing||!session||syncSession===session)&&<small className="air-paint-sync-status" role="status">{t(syncIssue || (syncing?'正在同步到键盘':!session
      ?'连接支持逐键灯光的 USB 键盘即可实时同步。':'开始光绘后，光迹会实时显示在键盘上。'))}</small>}
    {issue && name===null && <div className="air-paint-error" role="alert">{t(errors[issue]??issue)}
      {issue==='denied'&&<button className="text-button" onClick={()=>void bridge()?.postMessage({op:'privacy'}).catch(()=>{})}>{t('打开摄像头设置')}</button>}</div>}
    {compiled&&!drawing&&<div className="air-paint-actions">
      <Button icon={preview?<Square size={14}/>:<Play size={15}/>} disabled={!!busy} onClick={()=>{setTime(0);setPreview(!preview);}}>{t(preview?'停止预览':'预览动画')}</Button>
      {session && <Button disabled={!!busy||!available} busy={busy==='play'} onClick={()=>void output('play')}>{t('播放到键盘')}</Button>}
      {value.savedKey===signature?<Button icon={<FolderOpen size={15}/>} onClick={library}>{t('在作品库查看')}</Button>:
        <Button kind="primary" icon={<Save size={15}/>} disabled={!!busy||!available} onClick={()=>{saveID.current=crypto.randomUUID();setIssue('');setName(t('我的光绘'));}}>{t('保存作品')}</Button>}
    </div>}
    {name!==null&&<Modal title={t('保存灯效')} initialFocus="input" busy={!!busy} onClose={()=>setName(null)}
      footer={<><Button kind="ghost" disabled={!!busy} onClick={()=>setName(null)}>{t('取消')}</Button>
        <Button kind="primary" busy={busy==='save'} disabled={!!busy||!name.trim()||!available} onClick={()=>void output('save')}>{t('保存作品')}</Button></>}>
      <label className="form-field">{t('作品名称')}<input maxLength={80} value={name} disabled={!!busy} onChange={e=>setName(e.target.value)}
        onKeyDown={e=>{if(e.key==='Enter'&&!e.nativeEvent.isComposing){e.preventDefault();void output('save');}}}/></label>
      {issue&&<p role="alert" className="air-paint-error">{t(errors[issue]??issue)}</p>}</Modal>}
  </section>;
}
