import {useEffect,useMemo,useRef,useState} from 'react';
import type {CSSProperties,Dispatch,SetStateAction} from 'react';
import {FolderOpen,Play,Save,Sparkles} from 'lucide-react';
import {blank,getLayoutForModel,type KeyboardModel} from '../../shared/layout.mjs';
import {getKeyboardProfile,KEYBOARD_MODEL_IDS} from '../../shared/keyboard-models.mjs';
import {checkLightingDescription,describeLightingLayout,parseLightingDesign,renderLightingRecipe,
  type LightingDesignIssue,type LightingRecipe} from '../../shared/lighting-recipe.mjs';
import {applyArtworkAppearance,renderAnimation} from '../../shared/render-animation.mjs';
import {Keyboard} from './Keyboard';
import {keyboardGeometry} from './keyboard-geometry';
import {Button,Modal} from './primitives';
import {useLanguage,t as tr} from './i18n';
import type {Command,Scene} from './types';
import './ai-lighting.css';

type Design = {id:string;name:string;recipe:LightingRecipe;saved:boolean};
export type LightingDesignDraft = {prompt:string;result?:Design;previewModel?:KeyboardModel};
type ModelStatus = {model:string;scope:string};
type Host = {postMessage:(body:Record<string,unknown>)=>Promise<unknown>};
const designIssues:Record<LightingDesignIssue,string> = {
  keys: '这次生成用了当前键盘没有的键位。请重新生成。',
  color: '这次生成漏掉了指定色号。请重新生成。',
  gradient: '这次生成漏掉了渐变。请重新生成。',
  shape: '这次生成没有画出指定图案。请重新生成。',
  movement: '这次生成漏掉了移动效果。请重新生成。',
  breathing: '这次生成漏掉了呼吸效果。请重新生成。',
  flashing: '这次生成漏掉了闪烁效果。请重新生成。',
};
function host() {
  return (window as Window & {webkit?:{messageHandlers?:{lightingDesign?:Host}}}).webkit?.messageHandlers?.lightingDesign;
}

function ScenePreview({scene,model}: {scene:ReturnType<typeof renderLightingRecipe>|null;model:KeyboardModel}) {
  const layout = getLayoutForModel(model);
  const [animated,setAnimated] = useState<string[]|null>(null);
  useEffect(() => {
    setAnimated(null);
    if (!scene || scene.animation.effect === 'static') return;
    const {colors,animation} = scene;
    const media = window.matchMedia('(prefers-reduced-motion: reduce)');
    const start = performance.now();
    let timer:number|undefined;
    function sync() {
      window.clearInterval(timer);
      if (media.matches || document.hidden) {setAnimated(null);return;}
      timer = window.setInterval(() => setAnimated(renderAnimation(colors,animation,performance.now()-start,layout)),80);
    }
    sync();
    media.addEventListener('change',sync);
    document.addEventListener('visibilitychange',sync);
    return () => {window.clearInterval(timer);media.removeEventListener('change',sync);document.removeEventListener('visibilitychange',sync);};
  },[scene,layout]);
  const colors = animated ?? (scene ? applyArtworkAppearance(scene.colors,scene.animation) : blank(model));
  const geometry=keyboardGeometry[model];
  return <div className="ai-lighting-canvas" style={{'--ai-keyboard-ratio':geometry.width/geometry.height} as CSSProperties}><Keyboard layout={layout} modelId={model} colors={colors} lightPreview={Boolean(scene)}/></div>;
}

type Props = {
  value:LightingDesignDraft;setValue:Dispatch<SetStateAction<LightingDesignDraft>>;
  modelId:KeyboardModel;connected:boolean;playSession?:string;available:boolean;
  command:Command;play:(scene:Scene,session:string)=>Promise<void>;settings:()=>void;library:()=>void;
};
export function AILighting({value,setValue,modelId,connected,playSession,available,command,play,settings,library}:Props) {
  const en=useLanguage()==='en';
  const model = connected ? modelId : value.previewModel ?? modelId;
  const {result,prompt} = value;
  const scene = useMemo(() => result ? renderLightingRecipe(result.recipe,model) : null,[result?.recipe,model]);
  const [service,setService] = useState<ModelStatus|null>(null);
  const [busy,setBusy] = useState<'generate'|'play'|'save'|null>(null);
  const [name,setName] = useState<string|null>(null);
  const [issue,setIssue] = useState('');
  const [retryHint,setRetryHint] = useState<LightingDesignIssue|null>(null);
  const [sent,setSent] = useState<{id:string;session:string}|null>(null);
  const active = useRef<string|null>(null), mounted = useRef(false);
  const latest = useRef({modelId,playSession,play,available});
  latest.current = {modelId,playSession,play,available};

  useEffect(() => {
    mounted.current = true;
    const bridge = host();
    let current = true;
    if (bridge) void bridge.postMessage({op:'status'}).then(status => {
      if (current) setService(status as ModelStatus);
    }).catch(() => {if (current) setService({model:'',scope:''});});
    else setService({model:'',scope:''});
    return () => {
      current = false;mounted.current = false;
      if (active.current) void bridge?.postMessage({op:'cancel',id:active.current}).catch(()=>{});
      active.current = null;
    };
  },[]);
  function cancel() {
    const id = active.current;
    active.current = null;setBusy(null);
    if (id) void host()?.postMessage({op:'cancel',id}).catch(()=>{});
  }
  function finish(id:string) {
    if (active.current === id) {active.current=null;setBusy(null);}
  }
  async function output(design:Design,session:string,id:string) {
    const target = latest.current;
    if (!target.available || target.playSession !== session || active.current !== id) return;
    try {
      const rendered = renderLightingRecipe(design.recipe,target.modelId);
      await target.play({...rendered,name:design.name,modelId:target.modelId},session);
      if (active.current === id) setSent({id:design.id,session});
    } catch (error) {
      if (active.current === id) setIssue(tr("已保留预览。键盘播放失败。")+' '+tr((error as Error).message));
    }
  }
  async function generate() {
    const bridge=host();
    if (active.current || !available || !prompt.trim() || !bridge || !service?.scope) return;
    const id = crypto.randomUUID(), initialSession = playSession;
    active.current=id;setBusy('generate');setIssue('');
    try {
      const raw = await bridge.postMessage({op:'generate',id,scope:service.scope,prompt:prompt.trim(),
        layout:describeLightingLayout(model),feedback:retryHint});
      if (active.current !== id) return;
      let parsed;
      try { parsed=parseLightingDesign(raw,{upgradeLegacy:true}); }
      catch {throw new Error(tr("模型返回的灯效格式无法读取，请重新生成。"));}
      const checked = checkLightingDescription(parsed.recipe,prompt,model);
      if (checked.issue) {
        setRetryHint(checked.issue);
        setIssue(tr(designIssues[checked.issue]));
        return;
      }
      setRetryHint(null);
      const design={id,name:parsed.name || tr("我的灯效"),recipe:checked.recipe,saved:false};
      setValue(old=>({...old,result:design}));setSent(null);
      if (initialSession && latest.current.playSession===initialSession) {
        setBusy('play');
        await output(design,initialSession,id);
      }
    } catch (error) {if (active.current === id) setIssue(error instanceof Error ? error.message : String(error));}
    finally {finish(id);}
  }
  async function replay() {
    if (!result || !playSession || active.current) return;
    const id=crypto.randomUUID();
    active.current=id;setBusy('play');setIssue('');
    try {await output(result,playSession,id);} finally {finish(id);}
  }
  async function save() {
    if (!result || !name?.trim() || active.current || !available) return;
    const id=crypto.randomUUID(),savedName=name.trim();
    active.current=id;setBusy('save');setIssue('');
    try {
      // Save against the library's current layout. The recipe also renders on
      // the user's eventual keyboard, independently of the offline preview.
      await command({op:'saveScene',scene:{...renderLightingRecipe(result.recipe,modelId),
        modelId,id:result.id,name:savedName,lightingRecipe:result.recipe}},{silent:true});
      setValue(old=>old.result?.id === result.id ? {...old,result:{...old.result,name:savedName,saved:true}} : old);
      if (mounted.current) setName(null);
    } catch (error) {if (mounted.current) setIssue(tr((error as Error).message));}
    finally {finish(id);}
  }
  const playing = Boolean(playSession && sent?.id===result?.id && sent?.session===playSession);
  const examples=en ? [
    ['Breathing','Make the entire keyboard slowly breathe in red.'],
    ['Wave','Move a gradient of blue and violet from left to right.'],
    ['Heart','Draw a pink heart in the middle of the keyboard on a dark background.'],
  ] : [
    ['呼吸','整把键盘亮红色，像呼吸一样缓慢明暗交替。'],
    ['波浪','从左到右流动的波浪，颜色从蓝色渐变到紫色。'],
    ['爱心','在键盘中央画一颗粉色爱心，其他灯保持熄灭。'],
  ];
  return <section className="ai-lighting" aria-label={tr("AI 灯效")}>
    <div className="ai-lighting-compose">
      <div className="ai-prompt-heading">
        <label htmlFor="lighting-prompt">{tr("描述你的灯效")}</label>
        {!prompt&&!busy&&<div role="group" aria-label={en?'Example prompts':'示例描述'}>
          {examples.map(([label,text])=><button type="button" key={label} title={text} onClick={()=>{
            setIssue('');setRetryHint(null);setValue({...value,prompt:text});
            document.getElementById('lighting-prompt')?.focus();
          }}>{label}</button>)}
        </div>}
      </div>
      <textarea id="lighting-prompt" rows={2} maxLength={2000} value={prompt} disabled={!!busy}
        placeholder={tr("例如，整把键盘亮红色，像呼吸一样慢慢明暗变化")}
        onChange={e=>{setRetryHint(null);setIssue('');setValue({...value,prompt:e.target.value});}}/>
      <div className="ai-lighting-actions"><button type="button" className="text-button" data-configured={Boolean(service?.scope)} onClick={settings} disabled={!!busy}>
        {service?.scope && service.model ? tr("模型")+' · '+service.model : tr("设置模型与 API")}</button>
        <div>{busy==='generate' && <Button kind="ghost" onClick={cancel}>{tr("取消")}</Button>}
          <Button glass="action" kind="primary" icon={<Sparkles size={15}/>} busy={busy==='generate'} disabled={!!busy||!available||!prompt.trim()||!service?.scope} onClick={()=>void generate()}>
            {busy==='generate'?tr("正在生成…"):tr("生成灯效")}</Button></div></div>
      {issue && name===null && <p className="overlay-error ai-lighting-feedback" role="alert">{issue}</p>}
    </div>
    <div className="ai-lighting-preview">
      <div className="ai-lighting-heading">
        <div><h2>{result?.name||tr("灯效预览")}</h2>
          <span role="status">{playing?tr("已发送到键盘"):playSession?tr("生成后同步到键盘"):
            connected?tr("当前连接仅支持页面预览"):tr("离线预览 · 可保存到作品库")}</span>
        </div>
        <div className="ai-lighting-options">
          {connected ? <span>{getKeyboardProfile(model).name}</span> :
            <label>{tr("预览键盘")} <select value={model} disabled={!!busy} onChange={e=>setValue({...value,previewModel:e.target.value as KeyboardModel})}>
              {KEYBOARD_MODEL_IDS.map(id=><option key={id} value={id}>{getKeyboardProfile(id).name}</option>)}</select></label>}
          {result&&playSession&&<Button kind="ghost" disabled={!!busy||!available} icon={<Play size={15}/>} onClick={()=>void replay()}>{tr("播放到键盘")}</Button>}
          {result&&(result.saved ? <Button icon={<FolderOpen size={15}/>} onClick={library}>{tr("在作品库查看")}</Button> :
            <Button icon={<Save size={15}/>} disabled={!!busy||!available} onClick={()=>{setIssue('');setName(result.name);}}>{tr("保存作品")}</Button>)}
        </div>
      </div>
      <ScenePreview key={result?.id+'-'+model} scene={scene} model={model}/>
    </div>
    {name!==null&&<Modal title={tr("保存灯效")} initialFocus="input" busy={busy==='save'} onClose={()=>setName(null)}
      footer={<><Button kind="ghost" disabled={!!busy} onClick={()=>setName(null)}>{tr("取消")}</Button>
        <Button kind="primary" busy={busy==='save'} disabled={!name.trim()||!available} onClick={()=>void save()}>{tr("保存作品")}</Button></>}>
      <label className="form-field">{tr("作品名称")}<input maxLength={80} value={name} disabled={!!busy}
        onChange={e=>{setName(e.target.value);setIssue('');}} onKeyDown={e=>{if(e.key==='Enter'&&!e.nativeEvent.isComposing){e.preventDefault();void save();}}}/></label>
      {issue&&<p role="alert" className="overlay-error">{issue}</p>}</Modal>}
  </section>;
}
