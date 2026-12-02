import {useState} from 'react';
import {ArrowDown,ArrowUp,FolderOpen,Keyboard,Plus,Trash2} from 'lucide-react';
import {blankCard,cardName,type DeckCard,type DeckStep,type DeckTools} from './deck-types';

export function KeyField({tools,value,onChange}:{tools:DeckTools;value:string;onChange:(s:string)=>void}) {
  const {en,call,report}=tools;
  const [listening,setListening]=useState(false);
  async function record() {
    setListening(true);
    try {
      const result=await call<{key:string;cancelled:boolean}>('record');
      if(!result.cancelled)onChange(result.key);
    } catch(e){report(e)} finally{setListening(false)}
  }
  return <div className="deck-field-actions"><input aria-label={en?'Shortcut':'快捷键'} placeholder={en?'Unbound':'未绑定'} value={value} onChange={e=>onChange(e.target.value)}/>
    <button type="button" onClick={()=>listening?void call('cancelRecord').catch(report):void record()}><Keyboard size={15}/>{listening?(en?'Cancel recording':'取消录制'):(en?'Record key':'按键录制')}</button>
    {value&&<button type="button" onClick={()=>onChange('')}>{en?'Clear':'清空'}</button>}</div>
}
export function DeckArgument({action,value,onChange,tools}:{action:string;value:string;onChange:(v:string)=>void;tools:DeckTools}) {
  const {en,call,state,catalog,act,report}=tools;
  const t=(zh:string,english:string)=>en?english:zh;
  const options=action==='scene'?Object.entries(state.config.scenes).map(([id,s])=>({id,name:s.name||t('默认场景','Default scene')})):
    action==='labPage'?state.features.map(id=>({id,name:id})):action==='lighting'?state.works:
    action==='customCommand'?state.commands:action==='inputDevice'?catalog.inputs:action==='outputDevice'?catalog.outputs:
    (action==='shortcut'||action==='focus')?state.shortcuts.map(id=>({id,name:id})):null;
  if(options)return <div className="deck-field-actions"><select aria-label={t('操作目标','Action target')} value={value} onChange={e=>onChange(e.target.value)}>
    <option value="">{t('选择目标','Choose target')}</option>{options.map(o=><option key={o.id} value={o.id}>{o.name}</option>)}</select>
    {(action==='shortcut'||action==='focus')&&<button type="button" onClick={()=>void act('listShortcuts')}>{t('读取快捷指令','Load shortcuts')}</button>}</div>
  if(!['app','web','file','appKey'].includes(action))return null;
  const pick=async()=>{
    try {const result=await call<{value?:string}>(action==='file'?'pickFile':'pickApp');
      if(result.value)onChange(action==='appKey'?result.value+'|'+(value.split('|')[1]??''):result.value);
    }catch(e){report(e)}
  };
  return <div className="deck-field-actions"><input aria-label={t('操作目标','Action target')} value={value}
    placeholder={action==='web'?'https://…':action==='appKey'?'com.figma.Desktop|Shift+A':action==='file'?t('文档或文件夹路径','Document or folder path'):t('应用标识符','App bundle ID')}
    onChange={e=>onChange(e.target.value)}/>
    {action!=='web'&&<button type="button" onClick={()=>void pick()}><FolderOpen size={15}/>{t('选择','Choose')}</button>}</div>
}

type EditorProps={id:string;initial:DeckCard;tools:DeckTools;onClose:()=>void;firstKey?:string};
export function DeckCardEditor({id,initial,tools,onClose,firstKey}:EditorProps) {
  const {state,catalog,en,call,edit,act,report}=tools;
  const t=(zh:string,english:string)=>en?english:zh;
  const [draft,setDraft]=useState(initial),[binding,setBinding]=useState(firstKey??state.labels[id]??''),[keyChanged,changeKey]=useState(firstKey!==undefined);
  const [more,setMore]=useState(false),[saving,setSaving]=useState(false);
  const put=<K extends keyof DeckCard>(key:K,value:DeckCard[K])=>setDraft(old=>({...old,[key]:value}));
  const activeKey=state.config.cards[id]?.binding;
  const keyText=keyChanged?binding:(activeKey?binding:'');
  const options=(skip:string[]=[])=>catalog.actions.filter(a=>!skip.includes(a.id)).map(a=><option key={a.id} value={a.id}>{a[en?'en':'zh']}</option>);
  function updateStep(index:number,patch:Partial<DeckStep>) { put('steps',draft.steps.map((s,i)=>i===index?{...s,...patch}:s)) }
  function moveStep(i:number,d:number){const list=[...draft.steps];[list[i],list[i+d]]=[list[i+d],list[i]];put('steps',list)}
  async function save(){
    setSaving(true);
    const {binding:_,...fields}=draft;
    const payload={...fields,kind:'card',id,...(keyChanged?{key:binding}:{}),steps:draft.action==='sequence'?draft.steps:[]};
    if(await edit([payload]))onClose();
    setSaving(false);
  }
  return <section className="deck-editor" aria-label={t('编辑卡片','Edit card')}>
    <div className="deck-row"><h3>{state.config.cards[id]?t('编辑卡片','Edit card'):t('添加功能卡片','Add action card')}</h3>
      <button type="button" onClick={onClose}>{t('关闭','Close')}</button></div>
    <label>{t('功能','Action')}<select value={draft.action} onChange={e=>setDraft(old=>({...old,action:e.target.value,argument:'',steps:[]}))}>{options()}</select></label>
    <DeckArgument tools={tools} action={draft.action} value={draft.argument} onChange={s=>put('argument',s)}/>
    <label>{t('卡片名称','Card name')}<input value={draft.name} placeholder={catalog.actions.find(a=>a.id===draft.action)?.[en?'en':'zh']} onChange={e=>put('name',e.target.value)} maxLength={80}/></label>
    <div><span className="deck-label">{t('快捷键','Shortcut')}</span><KeyField tools={tools} value={keyText} onChange={s=>{setBinding(s);changeKey(true)}}/>
      {Object.keys(state.learned).length>0&&<select aria-label={t('已识别的设备按键','Learned controls')} value="" onChange={e=>{setBinding(e.target.value);changeKey(true)}}>
        <option value="">{t('使用已识别的设备按键','Use a learned control')}</option>{Object.entries(state.learned).map(([n,k])=><option key={n} value={n}>{n} · {k}</option>)}</select>}
    </div>
    <div className="deck-pair"><label>{t('生效范围','Binding scope')}<select value={draft.scope} onChange={e=>{const scope=e.target.value;setDraft(old=>({...old,scope,scene:scope==='scene'&&old.scene==='all'?state.scene:old.scene}))}}>
      {Object.entries({global:t('全局','Global'),app:t('指定应用','Specific app'),scene:t('指定场景','Specific scene'),panel:t('仅面板打开时','Panel open')}).map(([id,title])=><option key={id} value={id}>{title}</option>)}</select></label>
      <label>{t('所属场景','Scene')}<select value={draft.scene} onChange={e=>put('scene',e.target.value)}>{draft.scope!=='scene'&&<option value="all">{t('所有场景','All scenes')}</option>}
        {Object.entries(state.config.scenes).map(([id,s])=><option key={id} value={id}>{s.name||t('默认场景','Default scene')}</option>)}</select></label></div>
    {draft.scope==='app'&&<label>{t('仅在此应用生效','Only in this app')}<DeckArgument tools={tools} action="app" value={draft.application} onChange={s=>put('application',s)}/></label>}
    {draft.action==='sequence'&&<section className="deck-steps"><h4>{t('执行步骤','Steps')}</h4>{draft.steps.map((step,i)=><div className="deck-step" key={i}>
      <div className="deck-row"><b>{i+1}</b><select value={step.action} onChange={e=>updateStep(i,{action:e.target.value,argument:''})}>{options(['sequence','group','panel','notch','aiConfig'])}</select>
      <button disabled={!i} aria-label={t('上移','Move up')} onClick={()=>moveStep(i,-1)}><ArrowUp size={14}/></button><button disabled={i===draft.steps.length-1} aria-label={t('下移','Move down')} onClick={()=>moveStep(i,1)}><ArrowDown size={14}/></button>
      <button aria-label={t('移除步骤','Remove step')} onClick={()=>put('steps',draft.steps.filter((_,n)=>i!==n))}><Trash2 size={14}/></button></div>
      <DeckArgument action={step.action} value={step.argument??''} tools={tools} onChange={s=>updateStep(i,{argument:s})}/>
      <div className="deck-inline"><label>{t('等待毫秒','Wait (ms)')}<input type="number" min={0} max={30000} value={step.wait??0} onChange={e=>updateStep(i,{wait:Number(e.target.value)})}/></label>
      <label><input type="checkbox" checked={!!step.continueOnError} onChange={e=>updateStep(i,{continueOnError:e.target.checked})}/>{t('失败后继续','Continue on error')}</label>
      {JSON.stringify(state.config.cards[id]?.steps[i])===JSON.stringify(step)&&<button disabled={!state.enabled} onClick={()=>void act('step',{id,index:i})}>{t('测试此步','Test step')}</button>}</div>
    </div>)}<button onClick={()=>put('steps',[...draft.steps,{action:'settings'}])}><Plus size={14}/>{t('添加步骤','Add step')}</button></section>}
    <label>{t('屏幕顶部','Notch controls')}<select value={draft.notch} onChange={e=>put('notch',e.target.value)}>
      <option value="none">{t('不显示','Hidden')}</option><option value="fixed">{t('始终固定','Always pinned')}</option><option value="scene">{t('随场景显示','Follow scene')}</option></select></label>
    <button className="deck-link" onClick={()=>setMore(!more)}>{t('外观与分组','Appearance and group')}</button>
    {more&&<div className="deck-editor"><div className="deck-pair"><label>{t('图标（SF Symbols）','Icon (SF Symbols)')}<input value={draft.icon} onChange={e=>put('icon',e.target.value)}/></label>
      <label>{t('颜色','Color')}<input type="color" value={draft.color||'#68758b'} onChange={e=>put('color',e.target.value)}/></label></div>
      <div className="deck-pair"><label>{t('卡片大小','Card size')}<select value={draft.size} onChange={e=>put('size',Number(e.target.value))}><option value={1}>{t('标准','Standard')}</option><option value={2}>{t('大','Large')}</option></select></label>
      <label>{t('分组','Group')}<select value={draft.group} onChange={e=>put('group',e.target.value)}><option value="">{t('主面板','Main panel')}</option>
        {Object.entries(state.config.cards).filter(([key,c])=>key!==id&&c.action==='group').map(([key,c])=><option key={key} value={key}>{cardName(key,c,catalog,en)}</option>)}</select></label></div></div>}
    <div className="deck-actions"><button disabled={saving} className="deck-primary" onClick={()=>void save()}>{t('保存卡片','Save card')}</button>
      {state.config.cards[id]&&<button onClick={async()=>{if(await edit([{kind:'removeCard',id}]))onClose()}}>{t('移除卡片','Remove card')}</button>}</div>
  </section>
}
export {blankCard};
