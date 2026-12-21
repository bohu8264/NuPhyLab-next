import {useCallback, useEffect, useRef, useState} from 'react';
import {Check, MousePointer2, Play, Shuffle} from 'lucide-react';
import {Button, Switch} from './primitives';
import {useLanguage} from './i18n';
import {CharacterControls} from './CharacterControls';
import './character-choices.css';
import './egg-one.css';

const expressions=[
  ['cheer','星星眼','Starry'],['sleep','打瞌睡','Sleepy'],['dizzy','晕乎乎','Dizzy'],['shock','吓一跳','Startled'],
  ['smile','歪头笑','Sweet'],['grin','嘿嘿嘿','Hehe'],['smug','小得意','Smug'],['laugh','笑开花','Giggles'],
  ['blank','无语了','Really?'],['sob','呜呜呜','Sobbing']
] as const;
type Expression=typeof expressions[number][0];
type Mode='fixed'|'random';
type EggStatus = {enabled:boolean; listening:boolean; permission:boolean} &
  ({revealed:false} | {revealed:true; mode:Mode; expression:Expression; size:number; custom:boolean; positioning:boolean; placed:boolean});
type Request = {op:'status'|'permission'|'preview'|'move'|'cancel'|'reset'|'sizeStart'} |
  {op:'enable';value:boolean} | {op:'size';size:number} | {op:'select';value:Expression} | {op:'mode';value:Mode};
type EggBridge = {postMessage:(body:Request)=>Promise<EggStatus>};
const defaultSize=224;
function bridge(){
  return (window as unknown as {webkit?:{messageHandlers?:{eggOne?:EggBridge}}}).webkit?.messageHandlers?.eggOne;
}

export function EggOne() {
  const en=useLanguage()==='en';
  const [state,setState]=useState<EggStatus>();
  const [failed,setFailed]=useState(false);
  const [busy,setBusy]=useState(false);
  const serial=useRef(0);
  const send=useCallback(async(body:Request)=>{
    const id=++serial.current;
    if(body.op==='enable'||body.op==='permission'||body.op==='select'||body.op==='mode')setBusy(true);
    try {
      const host=bridge();
      if(!host)throw Error('Unavailable');
      const result=await host.postMessage(body);
      if(id===serial.current){
        setState(result);
        setFailed((body.op==='select'&&(!result.revealed||result.mode!=='fixed'||result.expression!==body.value))
          ||(body.op==='mode'&&(!result.revealed||result.mode!==body.value)));
      }
    }catch{if(id===serial.current)setFailed(true);}
    finally{if(id===serial.current)setBusy(false);}
  },[]);
  useEffect(()=>{
    const refresh=()=>{void send({op:'status'})};
    refresh();
    window.addEventListener('focus',refresh);
    window.addEventListener('nuphylab:egg-change',refresh);
    return ()=>{
      serial.current++;
      window.removeEventListener('focus',refresh);
      window.removeEventListener('nuphylab:egg-change',refresh);
      void bridge()?.postMessage({op:'cancel'}).catch(()=>{});
    };
  },[send]);

  // Wait for the saved switch value so a fresh profile never flashes "off".
  if(!state&&!failed)return null;
  const open=state?.revealed;
  const moving=!!open&&state.positioning;
  const placed=!!open&&state.placed;
  const random=!!open&&state.mode==='random';
  return <section className="egg-one character-grid">
    <article className="egg-card character-card" data-revealed={!!open}>
      <div className="egg-option">
        <Switch voiceId="egg-one" label={en?'Easter Egg 1':'彩蛋一'} checked={!!state?.enabled}
          disabled={!state||busy} onChange={value=>void send({op:'enable',value})}/>
        {open&&<div className="egg-hint" role="status">{moving
          ? (en?'Drag and release to save':'拖动表情，松手保存')
          : placed ? <><Check size={14}/>{en?'Saved · Drag again':'已保存，可继续拖动'}</>
          : <>{en?'Trigger':'触发按键'}{[1,2,3].map(key=><kbd key={key}>{key}</kbd>)}</>}</div>}
      </div>
      {open&&<div className="egg-details">
        <div className="egg-mode">
          <div role="group" aria-label={en?'Playback mode':'播放方式'}>
            <button type="button" data-mode="fixed" aria-pressed={!random} disabled={busy||moving}
              onClick={()=>{if(random)void send({op:'mode',value:'fixed'})}}>
              <MousePointer2/>{en?'Fixed':'指定'}
            </button>
            <button type="button" data-mode="random" aria-pressed={random} disabled={busy||moving}
              onClick={()=>{if(!random)void send({op:'mode',value:'random'})}}>
              <Shuffle/>{en?'Shuffle':'随机'}
            </button>
          </div>
          <span>{random?(en?'No repeats per round':'每轮不重复'):(en?'Choose one sticker':'选择一个表情')}</span>
        </div>
        <div className="egg-choices" role="group" aria-label={en?'Choose a sticker':'选择表情'}>
        {expressions.map(([id,zh,english])=>{
          const active=!random&&state.expression===id;
          const name=en?english:zh;
          return <button key={id} type="button" className={'character-choice'+(active?' egg-thumb':'')}
          data-expression={id} aria-pressed={active} disabled={busy||moving}
          title={random?(en?'Switch to Fixed and use '+name:'切换为指定「'+name+'」'):name}
          onClick={()=>{if(!active)void send({op:'select',value:id})}}>
          <img alt="" draggable={false} src={'/egg-one/'+id+'-thumb.png'}/>
          <span>{name}</span>
          {active&&<Check aria-hidden="true"/>}
        </button>;
        })}
        </div>
        <CharacterControls kind="egg" width={state.size} baseWidth={defaultSize} custom={state.custom}
          moving={moving} placed={placed} disabled={busy} onAction={op=>void send({op})}
          onResize={size=>{setState({...state,size});void send({op:'size',size})}}>
          <button type="button" className="egg-preview" disabled={busy||moving||!state.enabled}
            onClick={()=>void send({op:'preview'})}><Play/>{random?(en?'Try shuffle':'随机预览'):(en?'Preview':'播放预览')}</button>
        </CharacterControls>
      </div>}
      {failed ? <p role="alert">{en?'Could not sync with NuPhy Lab. Please try again.':'暂时无法同步彩蛋设置，请重试。'}</p>
        : open&&state.enabled&&!state.listening&&<div className="egg-access" role="status">
          <p>{state.permission
            ? (en?'Check permissions or restart NuPhy Lab.':'请检查权限或重新打开 NuPhy Lab。')
            : (en?'Allow Input Monitoring for NuPhy Lab in System Settings.':'请在系统设置中允许 NuPhy Lab 使用「输入监控」。')}</p>
          <Button kind="ghost" onClick={()=>void send({op:'permission'})} disabled={busy}>{en?'Open Settings':'打开系统设置'}</Button>
        </div>}
    </article>
  </section>;
}
