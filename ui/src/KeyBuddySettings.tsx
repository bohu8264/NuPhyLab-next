import {useCallback, useEffect, useRef, useState} from 'react';
import {Camera, Check, CircleHelp, Eye, EyeOff} from 'lucide-react';
import {Button, Switch} from './primitives';
import {useLanguage} from './i18n';
import './screen-replay.css';
import {CharacterControls,type Adjustment} from './CharacterControls';
import './key-buddy.css';

type BuddyState = {
  enabled:boolean; visible:boolean; permission?:boolean; listening?:boolean; width:number; custom:boolean; positioning:boolean; placed:boolean;
  activeId:string; preview?:string; hasCustom?:boolean; hasDraft?:boolean; photo?:string; generating?:boolean;
  model?:string; service?:string; modelScope?:string; imageConfirmed?:boolean; portraits?:Record<string,string>;
  game?:boolean; tucked?:boolean; failed?:boolean;
};
// Keep the existing native profile and its saved photo portrait intact.
type NativeState=Omit<BuddyState,'activeId'> & {cat:string};
type AnyaState=Pick<BuddyState,'enabled'|'visible'|'custom'|'positioning'|'placed'|'game'|'tucked'|'failed'> & {height:number};
type Bridge = {
  postMessage(body:{companion:'anya'}):Promise<AnyaState>;
  postMessage(body:unknown):Promise<NativeState>;
};
function bridge() {
  return (window as unknown as {webkit?:{messageHandlers?:{keyBuddy?:Bridge}}}).webkit?.messageHandlers?.keyBuddy;
}
type Collection={
  id:string; voiceId?:string; placementEvent:string; title:[string,string]; portraits:[string,string,string][];
  baseSize:number;
  request:(body:Record<string,unknown>)=>Promise<BuddyState>|undefined;
  photo?:{id:string; title:[string,string]; editorTitle:[string,string]};
};
const collections:Collection[]=[{
  id:'cats',baseSize:335,voiceId:'key-buddy',placementEvent:'nuphylab:buddy-change',title:['猫咪','Cats'],
  request:body=>bridge()?.postMessage(body).then(({cat,...s})=>({...s,activeId:cat})),
  portraits:[['black','黑猫','Black'],['tabby','橘虎斑','Tabby'],['tuxedo','黑白猫','Tuxedo'],
             ['calico','三花','Calico'],['siamese','暹罗','Siamese']],
  photo:{id:'custom',title:['我家的猫','My cat'],editorTitle:['用照片生成猫咪','Create a cat from a photo']}
},{
  id:'anya',baseSize:220,placementEvent:'nuphylab:anya-change',title:['阿尼亚','Anya'],portraits:[],
  request:body=>bridge()?.postMessage({...body,companion:'anya'}).then(({height,...s})=>({...s,width:height,activeId:'anya'}))
}];

export function KeyBuddySettings({onModels}:{onModels:()=>void}) {
  const en=useLanguage()==='en';
  return <section className="buddy-settings character-grid" aria-label={en?'Key Buddy':'键盘搭子'}>
    {collections.map(group=><BuddyCard key={group.id} group={group} onModels={onModels}/>)}
  </section>;
}

function BuddyCard({group,onModels}:{group:Collection;onModels:()=>void}) {
  const {request,photo,placementEvent}=group;
  const [tips,setTips]=useState(false);
  const en=useLanguage()==='en';
  const language=en?'en':'zh';
  const t=(zh:string,english:string)=>en?english:zh;
  const [state,setState]=useState<BuddyState>(),[portraits,setPortraits]=useState<Record<string,string>>({});
  const [error,setError]=useState(''),[busy,setBusy]=useState(''),[editor,setEditor]=useState(false);
  const [confirmedScope,confirm]=useState<string>();
  const epoch=useRef(0),lock=useRef(false);
  const update=useCallback((s:BuddyState)=>{
    setState(s);
    if(s.portraits)setPortraits(s.portraits);
  },[]);
  useEffect(()=>{
    let active=true;
    const refresh=(event?:Event)=>{
      if(lock.current)return;
      const seq=++epoch.current;
      request({op:event instanceof CustomEvent?'status':'catalog',language})?.then(s=>{
        if(active&&seq===epoch.current&&!lock.current)update(s);
      }).catch(e=>{if(active)setError(e.message??String(e))});
    };
    refresh();window.addEventListener('focus',refresh);
    window.addEventListener(placementEvent,refresh);
    return ()=>{
      active=false;epoch.current++;lock.current=false;
      window.removeEventListener(placementEvent,refresh);
      window.removeEventListener('focus',refresh);
      request({op:'dismiss',language})?.catch(()=>{});
    };
  },[language,request,update,placementEvent]);
  // Keep the range interactive while the window is resizing. Never drop the
  // last input or let a delayed reply overwrite a more recent slider value.
  const adjust=useCallback((op:Adjustment|'size',value?:number)=>{
    if(lock.current)return;
    const seq=++epoch.current;
    if(value!==undefined)setState(prev=>prev&&{...prev,width:value});
    request({op,value,language})?.then(s=>{
      if(seq===epoch.current){update(s);setError('')}
    }).catch(e=>{if(seq===epoch.current)setError(e.message??String(e))});
  },[language,request,update]);
  const moving=!!state?.positioning;
  const placed=!!state?.placed;
  async function change(op:string,value?:unknown) {
    if(lock.current&&op!=='dismiss')return;
    const seq=++epoch.current;
    // Desktop gestures only send a cue. Keep the request lock, but don't
    // disable and dim the entire card for a single round trip through WebKit.
    lock.current=true;
    if(group.id!=='anya'||!['pat','feed','game'].includes(op))setBusy(op);
    setError('');
    try {
      let s=await request({op,value,language,modelScope:state?.modelScope,
        confirmed:!!state?.modelScope&&confirmedScope===state.modelScope});
      if(seq!==epoch.current)return;
      if(op==='apply'||op==='generate')s=await request({op:'catalog',language});
      if(seq!==epoch.current)return;
      if(!s)throw new Error(t('请在 Mac 应用里打开。','Open this feature in the Mac app.'));
      update(s);
      if(['apply','dismiss','enable','visibility','preview'].includes(op)){setEditor(false);confirm(undefined)}
    } catch(e) {
      if(seq===epoch.current)setError(e instanceof Error?e.message:String(e));
    } finally {
      if(seq===epoch.current){lock.current=false;setBusy('')}
    }
  }
  const pending=!!busy||!state;
  const choices=[...group.portraits];
  if(photo&&state?.hasCustom)choices.push([photo.id,...photo.title]);
  const current=state?.preview??state?.activeId;
  const selected=choices.find(([id])=>id===current);
  const name=selected?t(selected[1],selected[2]):current==='draft'?t('新搭子','New buddy'):t('键盘搭子','Key Buddy');
  const visionOK=state?.imageConfirmed|| (!!state?.modelScope&&state.modelScope===confirmedScope);
  const title=t(...group.title);
  const editing=editor||!!state?.preview;
  const interactive=!pending&&!moving&&!!state?.visible;
  const isAnya=group.id==='anya';
  return <article className="buddy-card character-card" data-collection={group.id} aria-label={title}>
    <div className="buddy-option">
      <Switch voiceId={group.voiceId} label={title} checked={!!state?.enabled}
        disabled={pending||editing} onChange={v=>void change('enable',v)}/>
      <div className="buddy-hint" role="status">
        {moving?t('拖动搭子，松手保存','Drag and release to save')
          :placed?<><Check size={14}/>{t('已保存，可继续拖动','Saved · Drag again')}</>
          :state?.enabled&&!editing&&<button type="button" className="buddy-tool buddy-visibility" disabled={pending} onClick={()=>void change('visibility')}>
            {state.visible?<EyeOff/>:<Eye/>}{state.visible?t('隐藏','Hide'):t('显示','Show')}</button>}
      </div>
    </div>
    {isAnya?<div className="anya-interactions">
      <button type="button" className="character-choice" disabled={pending||moving}
        aria-label={interactive?t('轻点摸头','Pet Anya'):t('预览阿尼亚','Preview Anya')}
        title={interactive?t('轻点摸头','Pet Anya'):t('预览阿尼亚','Preview Anya')}
        onClick={()=>void change(interactive?'pat':'preview')}>
        <img src="./anya/standing.webp" alt="" draggable={false}/>
      </button>
      <div className="anya-tools">
        <span>{t('轻点摸头，双击躲起来','Click to pet. Double-click to hide.')}</span>
        <div>
          <button type="button" className="anya-feed" disabled={!interactive}
            title={t('点一下抛出花生，或拖到她面前','Click to toss or drag the peanut to her')}
            onPointerDown={e=>{if(e.isPrimary&&e.button===0)void change('feed',true)}}
            onClick={e=>{if(!e.detail)void change('feed')}}>
            <img src="./anya/peanut.svg" alt="" draggable={false}/>{t('喂花生','Feed')}
          </button>
          <button type="button" className="anya-read" disabled={!interactive} aria-pressed={!!state?.game}
            onClick={()=>void change('game')}><Eye/>{state?.game?t('收起','Close'):t('读心术','Mind reading')}</button>
        </div>
      </div>
    </div>:<div className="buddy-choices" role="group" aria-label={t('选择搭子','Choose a buddy')}>
      {choices.map(([id,zh,english])=><button key={id} type="button" className="character-choice"
        data-buddy={id} aria-pressed={current===id} disabled={pending||editor||moving}
        title={current===id&&!editing?t('点击预览','Click to preview'):t(zh,english)}
        onClick={()=>void change('preview',id)}>
        {portraits[id]&&<img src={portraits[id]} alt="" draggable={false}/>}<span>{t(zh,english)}</span>
        {state?.activeId===id&&<Check aria-label={t('正在使用','In use')}/>}
      </button>)}
    </div>}
    <CharacterControls kind="buddy" width={state?.width??group.baseSize} baseWidth={group.baseSize} custom={!!state?.custom}
      moving={moving} placed={placed} disabled={pending||editing} onAction={adjust} onResize={width=>adjust('size',width)}>
      {isAnya&&<button type="button" className="anya-help" aria-expanded={tips} aria-controls="anya-gestures"
        onClick={()=>setTips(v=>!v)}><CircleHelp/>{t('互动玩法','Gestures')}</button>}
      {photo&&!editing&&<button type="button" className="buddy-create" disabled={pending||moving}
        onClick={()=>{setEditor(true);setError('')}}><Camera/>{t('用照片生成','Create from photo')}</button>}
    </CharacterControls>
    {isAnya&&<dl id="anya-gestures" className="anya-gestures" hidden={!tips}>
      <dt>{t('轻点脸颊','Tap a cheek')}</dt><dd>{t('点哪边，她就眨哪边的眼睛。','She winks on that side.')}</dd>
      <dt>{t('揉揉头','Rub her head')}</dt><dd>{t('鼠标在发顶左右来回，她会笑开花。','Sweep across her hair and back to make her grin.')}</dd>
      <dt>{t('打招呼','Wave hello')}</dt><dd>{t('在脸旁左右挥动鼠标，她会挥手回应。','Wave back and forth beside her face. She waves back.')}</dd>
      <dt>{t('绕圈圈','Draw a circle')}</dt><dd>{t('鼠标绕脸一圈，她会晕乎乎。','Circle her face to make her dizzy.')}</dd>
      <dt>{t('喂花生','Feed her')}</dt><dd>{t('轻点抛出花生，或拖到嘴边松手。','Click Feed to toss a peanut, or drag it to her mouth.')}</dd>
      <dt>{t('捉迷藏','Peekaboo')}</dt><dd>{t('双击躲起来，点一下露出的头发叫她回来。','Double-click to hide. Tap her hair to bring her back.')}</dd>
    </dl>}
    {state?.preview&&(!editor||state.preview==='draft')&&<div className="replay-row buddy-preview" aria-live="polite">
      <div>{state.preview==='draft'&&portraits.draft&&<img src={portraits.draft} alt=""/>}<strong>{t('桌面预览','Desktop preview')} · {name}</strong></div>
      <div className="replay-actions"><Button disabled={pending} onClick={()=>void change('dismiss')}>{t('取消','Cancel')}</Button>
        <Button disabled={pending} onClick={()=>void change('apply')}>{state.preview==='draft'?(state.hasCustom?t('替换并使用','Replace & use'):t('保存并使用','Save & use')):t('使用这个搭子','Use this buddy')}</Button></div>
    </div>}
    {editor&&photo&&<div className="buddy-editor">
      <div className="buddy-editor-title"><strong>{t(...photo.editorTitle)}</strong><Button onClick={()=>void change('dismiss')}>{t('关闭','Close')}</Button></div>
      <div className="replay-row"><div><strong>{state?.model||t('选择看图模型','Choose a vision model')}</strong>
        {state?.service&&<p>{state.service}</p>}</div><Button disabled={pending} onClick={onModels}>{t('模型设置','Model settings')}</Button></div>
      <div className="replay-row buddy-photo"><div>{state?.photo&&<img src={state.photo} alt={t('选中的照片','Selected photo')}/>}
        <span>{t('点击生成时，照片才会发给上面的模型。保存后可离线使用。','Generate sends the photo to the model above. Your saved buddy works offline.')}</span></div>
        <Button disabled={pending} onClick={()=>void change('choosePhoto')}>{state?.photo?t('换一张照片','Change photo'):t('选择照片','Choose photo')}</Button></div>
      <div className="replay-row">{state?.modelScope&&!state.imageConfirmed&&<label className="buddy-confirm"><input type="checkbox" checked={!!visionOK}
        disabled={pending} onChange={e=>confirm(e.target.checked?state.modelScope:undefined)}/>{t('我已确认此模型支持图片','I confirm this model accepts images')}</label>}
        <Button disabled={pending||!state?.photo||!state.modelScope||!visionOK} onClick={()=>void change('generate')}>
          {busy==='generate'?t('正在生成…','Generating…'):state?.hasDraft?t('重新生成','Generate again'):t('生成','Generate')}</Button></div>
    </div>}
    {state?.failed&&<p role="alert">{t('加载失败，请重新打开开关。','Could not load Anya. Turn her off and back on.')}</p>}
    {state?.enabled&&state.permission===false&&<div className="replay-row buddy-permission">
      <div><strong>{t('输入监控权限','Input Monitoring')}</strong><p>{t('允许后，搭子就能跟随其他应用中的按键。','Allow access so your buddy can react when you type in other apps.')}</p></div>
      <Button disabled={pending} onClick={()=>void change('permission')}>{t('允许输入监控','Allow Input Monitoring')}</Button>
    </div>}
    {error&&<p role="alert">{error}</p>}
  </article>;
}
