import { rangeStyle } from "./rangeStyle";
import { GlassLens } from "./third-party/liquid-glass/glass-lens";
import {useCallback,useEffect,useRef,useState} from 'react';
import {AudioLines,BookOpen,Check,ChevronRight,Command,Grid2X2,Keyboard,Layers,Mic,Monitor,MousePointer2,Music,PanelTop,Play,Plus,Search,Settings2,Sparkles,Square,Star,Undo2,Volume2,Workflow} from 'lucide-react';
import {useLanguage} from './i18n';
import {Switch} from './primitives';
import {DeckCardEditor,KeyField} from './DeckCardEditor';
import {DeckScenes} from './DeckScenes';
import {blankCard,cardName,freshID,type DeckCatalog,type DeckCard,type DeckState,type DeckTools,type Edit} from './deck-types';
import './control-deck.css';

const categoryIcons={deck:Grid2X2,system:Settings2,app:Command,media:Music,window:Monitor,lab:Layers,device:Keyboard};
const categoryNames:Record<string,[string,string]>={deck:['控制台','Deck'],system:['系统','System'],app:['应用','Apps'],media:['媒体','Media'],window:['窗口','Windows'],lab:['Lab 功能','Lab tools'],device:['设备','Devices']};
const actionIcons:Record<string,typeof Grid2X2>={mic:Mic,volumeUp:Volume2,volumeDown:Volume2,voice:AudioLines,aiConfig:Sparkles,notch:PanelTop,group:Layers,sequence:Workflow,panel:Grid2X2};
type Tab='cards'|'library'|'scenes'|'settings';
type Editor={id:string;initial:DeckCard;key?:string};
type Bridge= {postMessage(body:unknown):Promise<unknown>};
function deckBridge(){return (window as Window & {webkit?:{messageHandlers?:{controlDeck?:Bridge}}}).webkit?.messageHandlers?.controlDeck}

export function ControlDeckSettings({entry,onModels}:{entry:{kind:string;serial:number};onModels:()=>void}) {
  const en=useLanguage()==='en';
  const t=(zh:string,english:string)=>en?english:zh;
  const [state,setState]=useState<DeckState|null>(null),[catalog,setCatalog]=useState<DeckCatalog|null>(null),[error,setError]=useState('');
  const [tab,setTab]=useState<Tab>('cards'),[editor,setEditor]=useState<Editor|null>(null);
  const [search,setSearch]=useState(''),[filter,setFilter]=useState('all'),[cat,setCat]=useState('all');
  const [prompt,setPrompt]=useState(''),[asking,setAsking]=useState(false),[keyFirst,setKeyFirst]=useState(false),[firstKey,setFirstKey]=useState('');
  const [learnID,setLearnID]=useState('knobLeft'),[learning,setLearning]=useState(false);
  const [sharedText,setSharedText]=useState('');
  const rev=useRef(0),mounted=useRef(true),nextPoll=useRef(0),recordedText=useRef(''),latestAction=useRef(0);
  const inputRef=useRef<HTMLTextAreaElement>(null),drag=useRef(''),editorAnchor=useRef<HTMLDivElement>(null);
  const report=useCallback((err:unknown)=>{if(mounted.current)setError(err instanceof Error?err.message:String(err))},[]);
  const call=useCallback(async <T,>(op:string,fields:Record<string,unknown>={}):Promise<T>=>{
    const bridge=deckBridge();if(!bridge)throw Error(en?'Open Control Deck in the NuPhy Lab Mac app.':'请在 Mac 上的 NuPhy Lab 中打开控制台。');
    return await bridge.postMessage({op,revision:rev.current,...fields}) as T;
  },[en]);
  const accept=useCallback((s:DeckState)=>{if(mounted.current&&s&&s.revision>=rev.current){rev.current=s.revision;setState(s)}},[]);
  const refresh=useCallback(async()=>{const ticket=++nextPoll.current;
    try{const snap=await call<DeckState>('state');if(ticket===nextPoll.current)accept(snap)}catch(e){if(ticket===nextPoll.current)report(e)}
  },[call,accept,report]);
  useEffect(()=>{mounted.current=true;let live=true;let timer:ReturnType<typeof setTimeout>;
    const poll=async()=>{await refresh();if(live)timer=setTimeout(poll,document.visibilityState==='visible'?1000:3500)};
    void poll();void call<DeckCatalog>('catalog').then(s=>{if(live)setCatalog(s)}).catch(report);
    return()=>{mounted.current=false;live=false;clearTimeout(timer);++nextPoll.current;void call('dismiss').catch(()=>{})};
  },[call,refresh,report]);
  useEffect(()=>{
    if(!state||!catalog)return;
    if(entry.kind.startsWith('control-deck-card-')){
      const id=entry.kind.slice('control-deck-card-'.length),c=state.config.cards[id];
      if(c){setTab('cards');setEditor({id,initial:c})}
    }
    if(entry.kind==='binding'){setKeyFirst(true);setTab('library')}
    if(entry.kind==='ai'){
      setEditor(null);setKeyFirst(false);
      inputRef.current?.focus({preventScroll:true});inputRef.current?.scrollIntoView({block:'nearest'});
    }
  },[entry,!!state,!!catalog]);
  useEffect(()=>{if(editor)editorAnchor.current?.scrollIntoView({block:'nearest'})},[editor?.id]);
  useEffect(()=>{const value=state?.transcript??'';if(value&&value!==recordedText.current)setPrompt(value);recordedText.current=value},[state?.transcript]);
  const act=async(op:string,fields:Record<string,unknown>={})=>{
    const opId=++latestAction.current;++nextPoll.current;setError('');
    try{const s=await call<DeckState>(op,fields);if(opId===latestAction.current){++nextPoll.current;accept(s)}return true}
    catch(e){if(opId===latestAction.current)report(e);return false}
    finally{if(mounted.current)void refresh()}
  };
  const edit=(edits:Edit[],review=false)=>act('edit',{edits,review});
  if(!state||!catalog)return <section className="deck-page" role="status">{error||t('正在读取控制台…','Loading Control Deck…')}</section>;
  const tools:DeckTools={state,catalog,en,busy:asking,call,act,edit,report};
  const working=asking||state.working,aiEligible=!!state.model;
  const byID=Object.fromEntries(catalog.actions.map(a=>[a.id,a]));
  const all=Object.entries(state.config.cards).sort(([ai,a],[bi,b])=>a.order-b.order||ai.localeCompare(bi));
  const selectedCards=all.filter(([id,c])=>(filter==='all'||(filter==='scene'&&(c.scene===state.scene||c.scene==='all'))||(filter==='fav'&&c.favorite)||(filter==='recent'&&state.recent.includes(id)))
    &&[cardName(id,c,catalog,en),state.labels[id],c.argument].join(' ').toLowerCase().includes(search.toLowerCase()));
  if(filter==='recent')selectedCards.sort(([a],[b])=>state.recent.indexOf(a)-state.recent.indexOf(b));
  const actions=catalog.actions.filter(a=>(cat==='all'||cat===a.category)&&[a.zh,a.en].join(' ').toLowerCase().includes(search.toLowerCase()));
  const controls:Record<string,string>={knobLeft:t('旋钮左转','Knob left'),knobRight:t('旋钮右转','Knob right'),knobPress:t('旋钮按压','Knob press'),aiKey:t('AI 键','AI key')};
  const tabs:[Tab,string][]=[['cards',t('我的控制台','My deck')],['library',t('功能库','Actions')],['scenes',t('场景','Scenes')],['settings',t('配置与记录','Settings & history')]];
  function selectTab(value:Tab){setTab(value);setSearch('');setEditor(null);setKeyFirst(false);setFirstKey('')}
  function newCard(action:string){const initial=blankCard(action);initial.order=(all.at(-1)?.[1].order??-1)+1;
    setEditor({id:freshID('card'),initial,key:keyFirst&&firstKey?firstKey:undefined});setKeyFirst(false);setFirstKey('')}
  async function runAI(){if(!prompt.trim()||working||state?.recording)return;setAsking(true);try{await act('ask',{prompt:prompt.trim()})}finally{if(mounted.current)setAsking(false)}}
  async function learn(){setLearning(true);try{const r=await call<{cancelled:boolean}>('record');if(!r.cancelled)await edit([{kind:'input',id:learnID,key:'@recorded'}])}catch(e){report(e)}finally{setLearning(false)}}
  const reorder=(target:string)=>{const id=drag.current;drag.current='';if(!id||id===target)return;
    const ids=all.map(([key])=>key).filter(key=>key!==id);ids.splice(ids.indexOf(target),0,id);
    void edit(ids.flatMap((id,order)=>state.config.cards[id].order===order?[]:[{kind:'card',id,order}]))};
  return <section className="deck-page">
    <div className="deck-header"><Switch label={t('启用控制台','Enable Control Deck')} voiceId="control-deck:enable" checked={state.enabled} onChange={value=>void act('enable',{value})}/>
      <div className="deck-inline"><button disabled={!state.enabled} onClick={()=>void act('panel')}><Grid2X2/>{t('打开面板','Open panel')}</button>
      <button disabled={!state.enabled} onClick={()=>void act('notch')}><PanelTop/>{t('顶部控制台','Notch controls')}</button></div></div>
    {state.needsRecovery&&<div className="deck-line deck-box" role="alert"><span>{state.notice}</span><button onClick={()=>void act('recover')}>{t('从本机备份恢复','Recover local backup')}</button></div>}
    {state.enabled&&!state.permission&&<div className="deck-line deck-box"><span>{t('全局快捷键需要 macOS 辅助功能权限。','Global shortcuts need macOS Accessibility access.')}</span><button onClick={()=>void act('permission')}>{t('检查权限','Check access')}</button></div>}
    <form className="deck-assistant" onSubmit={e=>{e.preventDefault();void runAI()}}>
      <div className="deck-row"><h3><Sparkles size={17}/>{t('AI 智能配置','Configure with AI')}</h3><button type="button" className="deck-link" onClick={onModels}>{state.model||t('设置模型与 API','Set up a model')}</button></div>
      <textarea ref={inputRef} aria-label={t('配置需求','Configuration request')} maxLength={2000} rows={2} value={prompt} onChange={e=>setPrompt(e.target.value)} placeholder={t('例如，把 F9 设为打开 Codex','For example, bind F9 to open Codex')} onKeyDown={e=>{if(e.key==='Enter'&&(e.metaKey||e.ctrlKey)){e.preventDefault();void runAI()}}}/>
      <div className="deck-actions"><button type="button" disabled={working} onClick={()=>void act(state.recording?'finishVoice':'voice')}>{state.recording?<Square/>:<Mic/>}{state.recording?t('结束并核对转写','Finish and review'):t('语音输入','Dictate')}</button>
      {state.recording&&<button type="button" onClick={()=>{setPrompt('');void act('cancelVoice')}}>{t('取消录音','Cancel recording')}</button>}
      {working?<button type="button" onClick={()=>void act('cancelAI')}>{t('正在配置 · 取消','Configuring · Cancel')}</button>:<button type="submit" className="deck-primary" disabled={!aiEligible||!prompt.trim()||state.recording}>{t('提交配置','Configure')}</button>}</div>
    </form>
    {error&&<p className="deck-error" role="alert">{error}</p>}
    {state.pending?<section className="deck-review" aria-live="polite"><h3>{t('核对配置更改','Review changes')}</h3>
      {state.pending.warnings.map((v,i)=><p key={i} className="deck-warn">{v}</p>)}<ul>{state.pending.rows.map((v,i)=><li key={i}>{v}</li>)}</ul>
      <div className="deck-actions"><button className="deck-primary" onClick={()=>void act('confirm',{id:state.pending!.id})}><Check/>{t('确认应用','Apply changes')}</button><button onClick={()=>void act('discard')}>{t('取消','Cancel')}</button></div></section>
      :state.notice&&<div className={'deck-feedback'+(state.error?' deck-error':'')} role="status"><b>{state.notice}</b>
      {state.rows.length>0&&<><ul>{state.rows.map((r,i)=><li key={i}>{r}</li>)}</ul>{state.history[0]&&<button onClick={()=>void act('undo',{id:state.history[0].id})}><Undo2/>{t('撤销本次配置','Undo this change')}</button>}</>}</div>}
    <nav className="deck-tabs lab-segments" aria-label={t('控制台栏目','Control Deck sections')}><GlassLens value={tab}/>{tabs.map(([id,l])=><button key={id} aria-current={tab===id?'page':undefined} onClick={()=>selectTab(id)}>{l}</button>)}</nav>
    {(tab==='cards'||tab==='library')&&<><div className="deck-row deck-filters">
      <label className="deck-search"><Search size={16}/><input aria-label={t('搜索功能','Search actions')} placeholder={t('搜索功能或键位','Search actions or keys')} value={search} onChange={e=>setSearch(e.target.value)}/></label>
      {tab==='cards'?<><select aria-label={t('卡片筛选','Card filter')} value={filter} onChange={e=>setFilter(e.target.value)}>{Object.entries({all:t('全部卡片','All cards'),scene:t('当前场景','Current scene'),fav:t('收藏','Favorites'),recent:t('最近使用','Recent')}).map(([k,v])=><option key={k} value={k}>{v}</option>)}</select>
      <button onClick={()=>selectTab('library')}><Plus/>{t('添加功能','Add action')}</button></>:<><select aria-label={t('功能分类','Category')} value={cat} onChange={e=>setCat(e.target.value)}><option value="all">{t('全部分类','All categories')}</option>{Object.entries(categoryNames).map(([k,n])=><option key={k} value={k}>{n[en?1:0]}</option>)}</select>
      <button onClick={()=>setKeyFirst(!keyFirst)}><MousePointer2/>{t('先选按键','Key first')}</button></>}</div>
      {keyFirst&&<div className="deck-box deck-editor"><h3>{t('选择键盘或鼠标按键，再选择下方功能','Choose an input, then an action below')}</h3><KeyField tools={tools} value={firstKey} onChange={setFirstKey}/></div>}
      <div ref={editorAnchor}>{editor&&<DeckCardEditor key={editor.id} tools={tools} id={editor.id} initial={editor.initial} firstKey={editor.key} onClose={()=>setEditor(null)}/>}</div>
      {tab==='cards'?<div className="deck-cards">{selectedCards.map(([id,c])=>{const a=byID[c.action],Icon=actionIcons[c.action]||categoryIcons[a?.category as keyof typeof categoryIcons]||Grid2X2;
        return <article key={id} draggable onDragStart={()=>{drag.current=id}} onDragEnd={()=>{drag.current=''}} onDragOver={e=>e.preventDefault()} onDrop={e=>{e.preventDefault();reorder(id)}} className="deck-card" style={c.color?{borderTopColor:c.color}:undefined}>
        <div className="deck-row"><Icon size={19}/><button className="deck-icon" title={t('收藏卡片','Favorite card')} aria-pressed={c.favorite} onClick={()=>void edit([{kind:'card',id,favorite:!c.favorite}])}><Star size={15} className={c.favorite?'marked-outline':undefined}/></button></div>
        <button className="deck-text" onClick={()=>setEditor({id,initial:c})}>{cardName(id,c,catalog,en)}</button>
        <small>{state.states[c.action]||state.labels[id]}</small>{state.issues[id]&&<small className="deck-warn">{state.issues[id]}</small>}
        {['play','musicInfo'].includes(c.action)&&state.artwork&&<img className="deck-cover" alt={t('当前曲目封面','Current track artwork')} src={state.artwork}/>}
        {['volumeUp','volumeDown'].includes(c.action)&&state.states[c.action]&&<input type="range" style={rangeStyle(Number.parseInt(state.states[c.action],10))} min="0" max="100" aria-label={t('设置输出音量','Set output volume')} disabled={!state.enabled} value={Number.parseInt(state.states[c.action],10)} onChange={e=>void act('setVolume',{id,value:Number(e.target.value)/100})}/>}
        <div className="deck-row"><button className="deck-link" onClick={()=>setEditor({id,initial:c})}>{t('编辑绑定','Edit binding')}</button><button className="deck-icon" title={t('执行功能','Run action')} disabled={!state.enabled||!!state.issues[id]} onClick={()=>void act('run',{id})}><Play size={15}/></button></div></article>})}</div>
        :<div className="deck-box">{actions.map(a=>{const Icon=categoryIcons[a.category as keyof typeof categoryIcons]||BookOpen;return <button className="deck-catalog-item" key={a.id} onClick={()=>newCard(a.id)}><Icon size={17}/><span>{a[en?'en':'zh']}</span><small>{categoryNames[a.category]?.[en?1:0]}</small><ChevronRight size={15}/></button>})}</div>}
      {!(tab==='cards'?selectedCards:actions).length&&<small>{t('没有匹配的功能。','No matching actions.')}</small>}</>}
    {tab==='scenes'&&<DeckScenes tools={tools}/>}
    {tab==='settings'&&<div className="deck-stack"><div className="deck-box deck-editor">
      <h3>{t('设备触发键','Device controls')}</h3><small>{t('分别录制设备实际发出的按键。可识别的旋钮方向和 AI 键会出现在卡片的快捷键选项中。','Record the key emitted by each control. Recognized knob inputs and AI keys become available in the card editor.')}</small>
      <div className="deck-inline"><select aria-label={t('设备操作','Device input')} value={learnID} onChange={e=>setLearnID(e.target.value)}>{Object.entries(controls).map(([id,v])=><option key={id} value={id}>{v}</option>)}</select><span>{state.learned[learnID]}</span>
      <button onClick={()=>learning?void act('cancelRecord'):void learn()}><Keyboard/>{learning?t('取消录制','Cancel recording'):t('录制按键','Record input')}</button>
      {state.learned[learnID]&&<button onClick={()=>void edit([{kind:'input',id:learnID,key:''}])}>{t('清除','Clear')}</button>}</div></div>
      <div className="deck-box deck-editor"><Switch label={t('按键状态灯','Key status lights')} checked={!!state.config.lights?.enabled} onChange={value=>void edit([{kind:'setting',id:'lightsEnabled',value:String(value)}])}/>
      <small>{t('USB 键盘播放作品时，在绑定键上显示麦克风静音、AI 工作或完成、当前场景。','During USB artwork playback, bound keys can show mic mute, AI activity or completion, and the current scene.')}</small>
      {state.config.lights?.enabled&&<div className="deck-inline">{([['mic','lightMic','麦克风静音','Mic muted'],['running','lightRunning','AI 工作','AI working'],['done','lightDone','AI 完成','AI complete'],['scene','lightScene','当前场景','Current scene']] as const).map(([key,id,zh,eng])=><label key={key}>{t(zh,eng)} <input type="color" value={state.config.lights![key]} onChange={e=>void edit([{kind:'setting',id,value:e.target.value}])}/></label>)}</div>}</div>
      <div className="deck-box deck-editor"><h3>{t('配置文件','Configuration file')}</h3><div className="deck-inline">
      {([['export','导出','Export'],['import','导入并预览','Preview import'],['backup','恢复上次备份','Restore backup'],['reset','恢复默认','Restore defaults']] as const).map(([op,zh,eng])=><button key={op} onClick={()=>void act(op)}>{t(zh,eng)}</button>)}</div></div>
      <details className="deck-box deck-editor"><summary>{t('分享和获取配置','Share and discover setups')}</summary>
      <small>{t('配置可能包含本机文件路径、网址和自定义名称。打开草稿前可在下方核对，提交由你在 GitHub 上完成。','Setups may contain local file paths, URLs and custom names. Review yours below, then submit the draft yourself on GitHub.')}</small>
      <textarea readOnly rows={4} value={JSON.stringify({version:1,config:state.config},null,2)} aria-label={t('待分享的配置','Setup to share')}/>
      <div className="deck-inline"><button onClick={()=>void act('shareDraft')}>{t('复制配置并打开 GitHub 草稿','Copy setup and open GitHub draft')}</button><button onClick={()=>void act('community')}>{t('浏览社区配置','Browse shared setups')}</button></div>
      <textarea rows={3} maxLength={524288} value={sharedText} onChange={e=>setSharedText(e.target.value)} aria-label={t('粘贴分享的配置','Paste a shared setup')} placeholder={t('粘贴配置 JSON','Paste setup JSON')}/>
      <button disabled={!sharedText.trim()} onClick={()=>void act('pasteConfig',{text:sharedText})}>{t('预览导入内容','Preview shared setup')}</button></details>
      <div className="deck-box"><h3>{t('配置历史','Configuration history')}</h3>{state.history.length?state.history.map(h=><div className="deck-line" key={h.id}><div><b>{({Manual:t('手动配置','Manual'),AI:'AI',Undo:t('撤销','Undo'),Reset:t('恢复默认','Reset'),Import:t('导入','Import'),Backup:t('恢复备份','Backup')} as Record<string,string>)[h.source]||h.source}</b><small>{new Date(h.time).toLocaleString(en?'en-US':'zh-CN')}</small>{!!h.rows?.length&&<details><summary>{t('查看更改','View changes')}</summary><ul>{h.rows.map((row,i)=><li key={i}>{row}</li>)}</ul></details>}</div>
      <button onClick={()=>void act('undo',{id:h.id})}><Undo2/>{t('撤销','Undo')}</button></div>):<small>{t('保存配置后，这里会出现可撤销的记录。','Saved changes will appear here for undo.')}</small>}</div></div>}
    {(state.running||state.runLog.length>0)&&<div className="deck-box"><div className="deck-row"><h3>{t('执行记录','Action results')}</h3>{state.running&&<button onClick={()=>void act('cancelRun')}>{t('停止后续步骤','Stop remaining steps')}</button>}</div><ol>{state.runLog.map((r,i)=><li key={i}>{r}</li>)}</ol></div>}
  </section>
}
