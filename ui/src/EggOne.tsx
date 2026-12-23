import {useCallback, useEffect, useLayoutEffect, useRef, useState} from 'react';
import {Check, MousePointer2, Play, RotateCcw, Shuffle} from 'lucide-react';
import {Button, Switch} from './primitives';
import {useLanguage} from './i18n';
import triggerKeys from '../../shared/trigger-keys.json';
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
const primary=['main1','main2','main3','main4','main5','main6','main7','main8','main9','main10'] as const;
type Slot=typeof primary[number] | Expression;
type Slots=Partial<Record<Slot,string>>;
const originalKeys:Slots={main1:'Digit1',main2:'Digit2',main3:'Digit3'};
const keyNames=new Map(triggerKeys.map(({code,label})=>[code,label]));
function keyLabel(code:string|undefined,en:boolean){
  if(!code)return '+';
  if(code==='Space')return en?'Space':'空格';
  if(code==='Backspace')return en?'⌫':'退格';
  if(code==='Insert')return 'Ins';
  if(code==='Enter')return '↵';
  return keyNames.get(code)??code;
}
function sameKeys(a:Slots,b:Slots){
  return Object.keys(a).length===Object.keys(b).length&&Object.entries(a).every(([slot,code])=>b[slot as Slot]===code);
}

type OpenEgg=Extract<EggStatus,{revealed:true}>;
type Send=(body:Request)=>Promise<EggStatus|undefined>;
type Change={message:string;previous:Slots;next:Slots};

function EggGallery({state,en,busy,send}:{state:OpenEgg;en:boolean;busy:boolean;send:Send}){
  const {slots,positioning:moving,mode,expression}=state;
  const random=mode==='random';
  const [target,setTarget]=useState<Slot>();
  const [hint,setHint]=useState('');
  const [change,setChange]=useState<Change>();
  const shared=primary.filter(slot=>slots[slot]);
  const spare=primary.find(slot=>!slots[slot]);
  const name=(slot:Slot)=>{
    const row=expressions.find(([id])=>id===slot);
    return row?row[en?2:1]:(en?'Shared key ':'通用键 ')+slot.slice(4);
  };
  const cancel=useCallback(()=>{
    setTarget(undefined);
    setHint('');
    void send({op:'editKeys',value:false});
  },[send]);

  function arm(slot:Slot){
    if(target===slot){cancel();return}
    setChange(undefined);
    setHint('');
    setTarget(slot);
    // Start listening on click, without waiting for the WebKit round trip.
    void send({op:'editKeys',value:true}).then(result=>{
      if(!result?.revealed||!result.editingKeys)setTarget(current=>current===slot?undefined:current);
    });
  }
  async function commit(next:Slots,message?:string){
    setTarget(undefined);
    setHint('');
    setChange(undefined);
    // Reset and undo also use the native edit gate, without asking for a key.
    if(!target){
      const started=await send({op:'editKeys',value:true});
      if(!started?.revealed||!started.editingKeys)return;
    }
    const result=await send({op:'keys',slots:next});
    if(result?.revealed && sameKeys(result.slots,next) && message && !sameKeys(slots,next)){
      setChange({message,previous:slots,next});
    }
  }
  function assign(slot:Slot,code?:string){
    const next={...slots};
    const owner=code && (Object.keys(slots) as Slot[]).find(key=>slots[key]===code);
    if(owner)delete next[owner];
    if(code)next[slot]=code;else delete next[slot];
    if(!Object.keys(next).length){
      setHint(en?'Keep one key.':'至少保留一个键');return;
    }
    const label=keyLabel(code,en);
    const message=code
      ? (owner&&owner!==slot ? (en?label+' → '+name(slot):label+' 已改绑至'+name(slot))
          : (en?name(slot)+' · '+label+' saved':name(slot)+' 已绑定 '+label))
      : (en?'Key cleared':'已清除按键');
    void commit(next,message);
  }
  useEffect(()=>{
    if(!change)return;
    const timeout=window.setTimeout(()=>setChange(undefined),5000);
    return ()=>window.clearTimeout(timeout);
  },[change]);
  useLayoutEffect(()=>{
    if(!target)return;
    const slot=target;
    function record(event:KeyboardEvent){
      if(event.key==='Escape'||event.code==='Escape'){
        event.preventDefault();event.stopPropagation();cancel();return;
      }
      if(event.isComposing||event.metaKey||event.altKey||event.ctrlKey||event.shiftKey){
        setHint(en?'One key only':'请单独按键');return;
      }
      event.preventDefault();event.stopPropagation();
      if(event.repeat)return;
      const code=event.code.replace(/^Numpad([0-9])$/,'Digit$1');
      if(!keyNames.has(code)){
        setHint(en?'Try another key':'请换一个键');return;
      }
      assign(slot,code);
    }
    function outside(event:PointerEvent){
      if(!(event.target instanceof Element && event.target.closest('.egg-key,.egg-unbind,.egg-stop')))cancel();
    }
    window.addEventListener('keydown',record,true);
    window.addEventListener('pointerdown',outside,true);
    window.addEventListener('blur',cancel);
    return ()=>{
      window.removeEventListener('keydown',record,true);
      window.removeEventListener('pointerdown',outside,true);
      window.removeEventListener('blur',cancel);
    };
  });

  function keyButton(slot:Slot,sharedKey=false){
    const key=slots[slot], listening=target===slot;
    const label=key?keyLabel(key,en):(sharedKey?'+':en?'Set':'设置');
    const title=(en?'Set key for ':'设置按键 · ')+name(slot)+(key?' · '+label:'');
    return <button type="button" className="egg-key" key={slot} data-slot={slot}
      data-bound={!!key} aria-pressed={listening} disabled={busy||moving}
      title={title} aria-label={title} onClick={()=>arm(slot)}>
      <kbd>{listening?(sharedKey?'…':en?'Press':'请按键'):label}</kbd>
    </button>;
  }
  return <>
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
      <div className="egg-key-status" role="status">
        {target?<>
          <span>{hint||(en?'Press a key':'请按下按键')}</span>
          {slots[target]&&<button type="button" className="egg-unbind" onClick={()=>assign(target)}>{en?'Clear':'清除'}</button>}
          <button type="button" className="egg-stop" onClick={cancel}>{en?'Cancel':'取消'}</button>
        </>:change&&sameKeys(change.next,slots)?<>
          <span>{change.message}</span>
          <button type="button" className="egg-undo" disabled={busy||moving}
            onClick={()=>void commit(change.previous)}>{en?'Undo':'撤销'}</button>
        </>:<span>{random?(en?'No repeats per round':'每轮不重复'):(en?'Choose one sticker':'选择一个表情')}</span>}
      </div>
    </div>
    <div className="egg-choices" role="group" aria-label={en?'Stickers and keys':'表情和专属按键'}>
      {expressions.map(([id,zh,english])=>{
        const active=!random&&expression===id;
        const name=en?english:zh;
        return <div key={id} className="egg-sticker">
          <button type="button" className={'character-choice'+(active?' egg-thumb':'')}
            data-expression={id} aria-pressed={active} disabled={busy||moving}
            title={random?(en?'Switch to Fixed and use '+name:'切换为指定「'+name+'」'):name}
            onClick={()=>{if(!active)void send({op:'select',value:id})}}>
            <img alt="" draggable={false} src={'/egg-one/'+id+'-thumb.png'}/>
            <span>{name}</span>
            {active&&<Check aria-hidden="true"/>}
          </button>
          {keyButton(id)}
        </div>;
      })}
    </div>
    <div className="egg-shared">
      <span title={en?'Play the fixed or shuffled sticker':'按指定或随机模式播放'}>{en?'Shared keys':'通用按键'}</span>
      <div role="group" aria-label={en?'Up to ten shared keys':'通用按键，最多 10 个'}>
        {shared.map(slot=>keyButton(slot,true))}
        {spare&&keyButton(spare,true)}
      </div>
      <button className="egg-keys-reset" type="button" disabled={busy||moving||sameKeys(slots,originalKeys)}
        title={en?'Reset all keys to 1, 2, 3':'所有按键恢复为默认的 1、2、3'}
        onClick={()=>void commit(originalKeys,en?'Keys reset':'按键已重置')}><RotateCcw/>{en?'Reset keys':'重置按键'}</button>
    </div>
  </>;
}

type EggStatus = {enabled:boolean; listening:boolean; permission:boolean} &
  ({revealed:false} | {revealed:true; mode:Mode; expression:Expression; size:number; fullScreen:boolean; maxPercent:number; slots:Slots; editingKeys:boolean; custom:boolean; positioning:boolean; placed:boolean});
type Request = {op:'status'|'permission'|'preview'|'move'|'cancel'|'reset'|'sizeStart'} |
  {op:'enable'|'fullScreen'|'editKeys';value:boolean} | {op:'keys';slots:Slots} | {op:'size';size:number} | {op:'select';value:Expression} | {op:'mode';value:Mode};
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
    if(body.op==='enable'||body.op==='permission'||body.op==='select'||body.op==='mode'||body.op==='keys')setBusy(true);
    try {
      const host=bridge();
      if(!host)throw Error('Unavailable');
      const result=await host.postMessage(body);
      if(id===serial.current){
        setState(result);
        setFailed((body.op==='select'&&(!result.revealed||result.mode!=='fixed'||result.expression!==body.value))
          ||(body.op==='mode'&&(!result.revealed||result.mode!==body.value))
          ||(body.op==='keys'&&(!result.revealed||result.editingKeys||!sameKeys(result.slots,body.slots)))
          ||(body.op==='editKeys'&&(!result.revealed||result.editingKeys!==body.value)));
      }
      // A refresh can supersede a render while capture is being armed.
      // Still return the edit acknowledgement to the originating action.
      return result;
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

  // Wait for native preferences before drawing the switch.
  if(!state&&!failed)return null;
  const open=state?.revealed;
  const moving=!!open&&state.positioning;
  const placed=!!open&&state.placed;
  const random=!!open&&state.mode==='random';
  const assigned=open?expressions.filter(([id])=>state.slots[id]).length:0;
  return <section className="egg-one character-grid">
    <article className="egg-card character-card" data-revealed={!!open}>
      <div className="egg-option">
        <Switch voiceId="egg-one" label={en?'Easter Egg 1':'彩蛋一'} checked={!!state?.enabled}
          disabled={!state||busy} onChange={value=>void send({op:'enable',value})}/>
        {open&&<div className="egg-hint">{moving
          ? (en?'Drag and release to save':'拖动表情，松手保存')
          : placed ? <><Check size={14}/>{en?'Saved · Drag again':'已保存，可继续拖动'}</>
          : <span>{en?'Sticker keys':'表情按键'} {assigned}/{expressions.length}</span>}</div>}
      </div>
      {open&&<div className="egg-details">
        <EggGallery state={state} en={en} busy={busy} send={send}/>
        <CharacterControls kind="egg" width={state.size} baseWidth={defaultSize} custom={state.custom}
          moving={moving} placed={placed} disabled={busy} onAction={op=>void send({op})}
          screen={{active:state.fullScreen,maxPercent:state.maxPercent,toggle:value=>{
            setState({...state,fullScreen:value});void send({op:'fullScreen',value});
          }}}
          onResize={size=>{setState({...state,size,fullScreen:false});void send({op:'size',size})}}>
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
