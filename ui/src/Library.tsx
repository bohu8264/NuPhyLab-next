import { GlassLens } from "./third-party/liquid-glass/glass-lens";
import {originalScenePalette} from './originalEffectPalette';
import {displayPresetName} from '../../shared/preset-names.mjs';
import {getKeyboardProfile} from '../../shared/keyboard-models.mjs';
import {getLayoutModel} from '../../shared/layout.mjs';
import { t as tr, dateLocale, useLanguage } from "./i18n";
import "./library-native-v5.css";
import "./library-closeout-v6.css";
import './library-play-edit-v8.css';
import {lightingUnavailableMessage} from '../../shared/device-status.mjs';
import type {ConnectionDisplay} from '../../shared/connection-display.mjs';
import {connectionCopy} from './connection-copy-v7';
import { useEffect, useLayoutEffect, useMemo, useRef, useState, type ReactNode } from "react";
import {
  CircleAlert,
  Download,
  Eye,
  FolderOpen,
  Import,
  MoreHorizontal,
  Pencil,
  Play,
  Pause,
  Plus,
  Search,
  Trash2,
} from "lucide-react";
import { watchLightingKeys } from "./lightingKeyEvents";
import { exportScenes } from "./api";
import { Keyboard, lightingPeak } from "./Keyboard";
import { Button, Empty, Modal, run } from "./primitives";
import { presetCatalog } from "./presets";
import { applyArtworkAppearance, renderAnimation } from "../../shared/render-animation.mjs";
import { createTypingEffect, isTypingTrigger, triggerPlaybackConfig, typingEffectHasLight, typingEffectThumbnail } from "../../shared/trigger.mjs";
import { audioThumbnail, createAudioPreview } from "../../shared/audio-preview.mjs";
import { lightingPresetKind, type Preset } from "../../shared/presets.mjs";
import {EffectColorEditor, colorsForScene, initialEffectColor, sceneWithColors, originalEffectColors} from "./EffectColors";
import type { AppState, Command, Key, Notify, Scene, EffectColors } from "./types";
const effectNames: Record<string, string> = {
  static: "静态",
  move: "移动",
  pulse: "呼吸",
  wave: "波浪",
  frames: "逐帧",
};
type LightingKind = ReturnType<typeof lightingPresetKind>;
export type LightingFilter = 'all' | LightingKind;
export type PresetStyle = 'all' | 'pattern' | 'motion';

const lightingKindLabels = {
  all: ['全部灯效', 'All effects'],
  trigger: ['按键触发', 'Key-triggered'],
  audio: ['音乐律动', 'Music-reactive'],
  normal: ['普通灯效', 'Standard lighting'],
} as const;
export function lightingKindLabel(kind: LightingFilter, en: boolean) {
  return lightingKindLabels[kind][en ? 1 : 0];
}
export function matchesLightingWork(work: Scene | Preset, query: string, kind: LightingFilter, style: PresetStyle) {
  if (kind !== 'all' && lightingPresetKind(work) !== kind) return false;
  if ((kind === 'all' || kind === 'normal') && 'category' in work && style !== 'all' && work.category !== style) return false;
  if (!query) return true;
  const text = 'description' in work
    ? [work.name, tr(work.name), work.description, tr(work.description)]
    : [work.name, displayPresetName(work.name, tr)];
  return text.some(value => value.toLowerCase().includes(query));
}
export function thumbnailColors(scene: Scene | Preset, layout: Key[]) {
  if (scene.audio) return audioThumbnail(layout, scene.audio);
  if (isTypingTrigger(scene.trigger)) return typingEffectThumbnail(layout, triggerPlaybackConfig(scene.trigger, scene.animation));
  return applyArtworkAppearance(scene.colors, scene.animation, layout);
}
const filterLabels = {all:'All effects', trigger:'Key press', audio:'Music sync', normal:'Standard'};

export function LightingFilters({kind, onKind, style, onStyle, presets}: {
  kind: LightingFilter | null; onKind: (kind: LightingFilter) => void;
  style: PresetStyle; onStyle: (style: PresetStyle) => void; presets: boolean;
}) {
  const en=useLanguage()==='en';
  return <div className="library-lighting-filters">
    <div className="lab-library-categories lab-segments" role="group" aria-label={en?'Lighting type':'灯效类型'}><GlassLens value={kind}/>
      {(['all','trigger','audio','normal'] as const).map(value =>
        <button key={value} type="button" aria-pressed={kind===value} onClick={()=>onKind(value)}>{en?filterLabels[value]:lightingKindLabel(value,false)}</button>)}
    </div>
    {presets && (kind==='all' || kind==='normal') && <select aria-label={en?'Preset style':'预设样式'} value={style} onChange={event=>onStyle(event.target.value as PresetStyle)}>
      <option value="all">{en?'All styles':'全部样式'}</option>
      <option value="pattern">{en?'Shapes':tr('动态图形')}</option>
      <option value="motion">{en?'Ambient':tr('氛围灯效')}</option>
    </select>}
  </div>;
}
export function Library({
  embedded, editLabel, playLabel, onInspect,
  state,
  layout,
  display,
  serviceError='',
  transitionBusy=false,
  onLoad,
  onPlay,
  onNew,
  command,
  notify,
}: {
  embedded?: {source:"saved"|"presets";search:string;onSearch:(value:string)=>void;onSource:(value:"saved"|"presets")=>void;renderActions?:(actions:ReactNode)=>ReactNode;hideEmpty?:boolean;kind?:LightingFilter;style?:PresetStyle;catalog?:Preset[];onResetFilters?:()=>void};
  editLabel?: string;
  playLabel?: string;
  onInspect?: (scene:Scene)=>void;
  state: AppState | null;
  layout: Key[];
  display?: ConnectionDisplay;
  serviceError?: string;
  transitionBusy?: boolean;
  onLoad: (scene: Scene) => void;
  onPlay: (scene: Scene) => void;
  onNew: () => void;
  command: Command;
  notify: Notify;
}) {
  const en=useLanguage()==='en';
  const [localSearch, setLocalSearch] = useState(""),
    [rename, setRename] = useState<Scene | null>(null),
    [name, setName] = useState(""),
    [deleting, setDeleting] = useState<Scene | null>(null),
    [menu, setMenu] = useState<string | undefined>(),
    [busy, setBusy] = useState(false),
    [formError,setFormError]=useState(""),[menuFlip,setMenuFlip]=useState(false);
  const menuAnchor=useRef<HTMLButtonElement|null>(null),dialogAnchor=useRef<HTMLElement|null>(null),menuFocus=useRef<"first"|"last">("first"),busyLock=useRef(false);
  const closeMenu=(restore=false)=>{setMenu(undefined);if(restore)menuAnchor.current?.focus();};
  const openMenu=(id:string|undefined,anchor:HTMLButtonElement,last=false)=>{menuAnchor.current=anchor;menuFocus.current=last?"last":"first";setMenuFlip(anchor.getBoundingClientRect().bottom+130>window.innerHeight);setMenu(menu===id?undefined:id);};
  const [localSource, setLocalSource] = useState<"saved" | "presets">("presets");
  const source=embedded?.source??localSource, setSource=embedded?.onSource??setLocalSource;
  const search=embedded?.search??localSearch, setSearch=embedded?.onSearch??setLocalSearch;
  const [localKind, setLocalKind] = useState<LightingFilter>('all');
  const [localStyle, setLocalStyle] = useState<PresetStyle>('all');
  const kind=embedded?.kind??localKind, style=embedded?.style??localStyle;
  const query=search.trim().toLowerCase();
  const [previewId, setPreviewId] = useState<string>();
  const outputBlocked=Boolean(serviceError)||!state?.device.connected||state.device.readOnly===true
    ||state.device.capabilities?.perKey===false||state.firmware?.compatible===false;
  const outputReason=serviceError?tr('本地服务未响应，暂不可播放到键盘。')
    :!state?tr('正在读取连接状态。')
    :outputBlocked?(connectionCopy(display?.workTitle)||tr(state.firmware?.compatible===false?'当前固件暂不支持逐键输出。':lightingUnavailableMessage(state))):'';
  const transitionBlocked=busy||transitionBusy;
  const triggerPlayReason=(scene:Scene)=>{
    if(!scene.trigger)return '';
    if((scene.animation.brightness??100)===0)return tr('作品亮度为 0%，调高后可启用按键触发。');
    if(isTypingTrigger(scene.trigger)){
      const config=triggerPlaybackConfig(scene.trigger,scene.animation);
      if(config.brightness===0)return tr('作品亮度为 0%，调高后可启用按键触发。');
      return !typingEffectHasLight(config)
        ?tr('当前设置下图案没有亮起的按键，请调整颜色或作品亮度。'):'';
    }
    if(!layout.some(key=>scene.colors[key.index]?.toLowerCase()!=='#000000'))return tr('图案中还没有亮起的按键，先编辑图案。');
    if(!applyArtworkAppearance(scene.colors,scene.animation,layout).some((color,index)=>layout.some(key=>key.index===index)&&color.toLowerCase()!=='#000000'))return tr('当前设置下图案没有亮起的按键，请调整颜色或作品亮度。');
    return '';
  };
  const playFromLibrary=(scene:Scene)=>{
    if(outputBlocked||transitionBlocked||Boolean(triggerPlayReason(scene)))return;
    setPreviewId(undefined);onPlay(scene);
  };
  const catalog = useMemo(() => embedded?.catalog ?? (layout.length ? presetCatalog(layout) : []), [layout,embedded?.catalog]);
  const [editingColor, setEditingColor] = useState<string>();
  const [colorEdits, setColorEdits] = useState<Record<string,EffectColors>>({});
  const [colorSave, setColorSave] = useState<{scene:Scene;id:string;copy:boolean}|null>(null);
  const editKey=(id:string|undefined)=>JSON.stringify([getLayoutModel(),source,id]);
  const customCatalog=useMemo(()=>catalog.map(preset=>{
    const patch=colorEdits[JSON.stringify([getLayoutModel(),'presets',preset.id])];
    return patch ? sceneWithColors(preset,patch) : preset;
  }),[catalog,colorEdits]);
  const colorPanel=(base:Scene,work:Scene,preset=false)=>{
    const key=editKey(base.id), open=editingColor===key;
    const update=(patch:EffectColors)=>setColorEdits(current=>({...current,[key]:{...current[key],...patch}}));
    const restore=()=>{
      // A saved audio work can predate editable gradients and already have a
      // personal single color. Returning from a trial must recover that look.
      if(base.audio&&!base.audio.palette&&colorEdits[key])
        update({colorMode:base.audio.colorMode,color:base.audio.color,palette:undefined});
      else update(originalEffectColors(base));
    };
    const title=preset?tr(base.name):displayPresetName(base.name,tr);
    return <div className="library-color-editor"><button type="button" className="library-color-toggle" aria-expanded={open}
      aria-label={(en?'Edit colors for ':'调整配色 · ')+title} onClick={()=>setEditingColor(open?undefined:key)}>{en?'Colors':'配色'}</button>
      {open&&<><EffectColorEditor initialPalette={()=>originalScenePalette(base,layout)} value={colorsForScene(work)} fallbackColor={initialEffectColor(work)}
        onChange={update} onRestore={restore} restoreEnabled={Boolean(colorEdits[key]||colorsForScene(work).colorMode||colorsForScene(work).palette)}/>
        <Button kind="ghost" disabled={transitionBlocked} onClick={event=>{
          dialogAnchor.current=event.currentTarget;
          setColorSave({scene:work,id:preset?crypto.randomUUID():work.id!,copy:preset});setName(title);setFormError('');
        }}>{preset?(en?'Save to my works':'存入我的作品'):(en?'Save colors':'保存配色')}</Button></>}
    </div>;
  };
  const saveColors=async()=>{
    if(!colorSave||!name.trim()||busyLock.current)return;
    busyLock.current=true;setBusy(true);setFormError('');
    try{
      const {scene,id,copy}=colorSave;
      // Catalog IDs and display metadata belong only to the built-in presets.
      const work:Scene=copy?{name:name.trim(),id,modelId:getLayoutModel(),colors:scene.colors,animation:scene.animation,
        ...(scene.trigger?{trigger:scene.trigger}:{}),...(scene.audio?{audio:scene.audio}:{})}:{...scene,id,name:name.trim()};
      if(work.audio)work.colors=audioThumbnail(layout,work.audio);
      await command({op:'saveScene',scene:work},{silent:true});
      if(!copy)setColorEdits(current=>{
        const next={...current}; delete next[editKey(scene.id)];return next;
      });
      setColorSave(null);notify('作品已保存到这台 Mac','success');
    }catch(error){setFormError(error instanceof Error?error.message:tr('保存失败，请重试。'));}
    finally{busyLock.current=false;setBusy(false);}
  };
  const previewEffect = customCatalog.find(preset => preset.id === previewId)?.trigger?.effect;
  const matchingPresets = customCatalog.filter(preset=>matchesLightingWork(preset,query,kind,style));
  useEffect(() => { setPreviewId(undefined); setMenu(undefined); }, [source, kind, style, search]);
  useEffect(() => { setPreviewId(undefined); setRename(null); setDeleting(null); setMenu(undefined); setEditingColor(undefined); setColorSave(null); setColorEdits({}); }, [layout]);
  useEffect(() => {
    const hide = () => { if (document.hidden) setPreviewId(undefined); };
    document.addEventListener("visibilitychange", hide);
    return () => document.removeEventListener("visibilitychange", hide);
  }, []);
  useEffect(() => {
    if (!menu) return;
    const outside = (event: PointerEvent) => { if (!(event.target as Element).closest(".lab-library-menu")) setMenu(undefined); };
    const escape = (event: KeyboardEvent) => { if (event.key === "Escape") {event.preventDefault();closeMenu(true);} };
    document.addEventListener("pointerdown",outside); document.addEventListener("keydown",escape);
    return () => {document.removeEventListener("pointerdown",outside); document.removeEventListener("keydown",escape);};
  },[menu]);
  useEffect(()=>{if(menu){const items=document.querySelectorAll<HTMLButtonElement>('.lab-library-dropdown [role="menuitem"]:not([disabled])');(menuFocus.current==="last"?items[items.length-1]:items[0])?.focus();}},[menu]);
  const requestExport=(list:Scene[],filename:string)=>{try{exportScenes(list,filename);notify("已请求导出，请到下载文件夹检查。","success");}catch(error){notify(error instanceof Error?error.message:"无法请求导出，请重试。");}};
  const openPreset = (preset: Preset, play=false) => {
    if(transitionBlocked)return;
    setPreviewId(undefined);
    // Preset identity belongs to the catalog; each saved edit gets a fresh scene ID.
    const scene:Scene={ name: tr(preset.name), colors: preset.colors, animation: preset.animation,
      ...(preset.trigger?{trigger:{...preset.trigger}}:{}), ...(preset.audio?{audio:{...preset.audio}}:{}) };
    if(play)playFromLibrary(scene);else onLoad(scene);
  };
  const fileInput = useRef<HTMLInputElement>(null),searchInput = useRef<HTMLInputElement>(null);
  const clearSearch = () => { setSearch(""); searchInput.current?.focus(); };
  const scenes = state?.scenes || [],
    filtered = scenes.filter(scene=>matchesLightingWork(scene,query,kind,style));
  const importFile = async (file?: File) => {
    if (!file||busyLock.current) return;
    busyLock.current=true;setBusy(true);
    try {
      const value = JSON.parse(await file.text());
      const list = Array.isArray(value)
        ? value
        : Array.isArray(value.scenes)
          ? value.scenes
          : value.colors
            ? [value]
            : null;
      if (!list) throw new Error("文件里没有可导入的作品");
      await command({ op: "importScenes", scenes: list },{silent:true});
      setSource("saved");
      setLocalKind("all");setLocalStyle("all");embedded?.onResetFilters?.();
      setSearch("");
      setPreviewId(undefined);
      notify(`已导入 ${list.length} 个作品`, "success");
    } catch (error) {
      if (error instanceof SyntaxError)
        notify("无法读取 JSON 文件，请检查文件格式");
      else if (error instanceof Error) notify(error.message);
    } finally {
      if (fileInput.current) fileInput.current.value = "";
      busyLock.current=false;setBusy(false);
    }
  };
  const renameScene = async () => {
    if(!rename||busyLock.current)return;
    if(!name.trim()){setFormError("请输入作品名称。");return;}
    busyLock.current=true;setFormError("");
    setBusy(true);
    try {
      await command({
        op: "saveScene",
        scene: { ...rename, name: name.trim() },
      },{silent:true});
      setRename(null);
      notify("作品已重命名", "success");
    } catch(error){setFormError(tr("名称未能保存。已保留输入，请重试。")+(error instanceof Error?` ${tr(error.message)}`:""));
    } finally {
      busyLock.current=false;
      setBusy(false);
    }
  };
  const deleteScene=async()=>{
    if(!deleting||busyLock.current)return;
    busyLock.current=true;setBusy(true);setFormError('');
    try{await command({op:'deleteScene',id:deleting.id},{silent:true});setDeleting(null);notify('作品已删除','success');}
    catch(error){setFormError(tr('作品尚未删除，请重试。')+(error instanceof Error?` ${tr(error.message)}`:''));}
    finally{busyLock.current=false;setBusy(false);}
  };
  const actions=(
    <div className="lab-library-actions">
      <Button kind="ghost" title={tr("导入")} icon={<Import size={16}/>} disabled={busy} onClick={() => fileInput.current?.click()}><span>{tr("导入")}</span></Button>
      <Button kind="ghost" title={embedded?(en?"Export lighting":"导出灯光"):tr("导出全部")} icon={<Download size={16}/>} disabled={!scenes.length} onClick={() => requestExport(scenes,tr("NuPhy Lab-作品.json"))}><span>{embedded?(en?"Export lighting":"导出灯光"):tr("导出全部")}</span></Button>
      <Button glass="action" kind="primary" icon={<Plus size={16}/>} disabled={transitionBlocked} onClick={onNew}>{embedded?(en?"New lighting":"新建灯光"):tr("新建作品")}</Button>
    </div>
  );
  return (
    <section className={"lab-library-page library-play-edit-v8"+(embedded?" unified-lighting-items":"")}>
      {!embedded&&<div className="lab-library-tabs lab-segments" role="tablist" aria-label={tr("作品来源")}><GlassLens value={source}/>
        <button role="tab" aria-selected={source === "presets"} onClick={() => {setSource("presets"); setSearch("");}}>{tr("默认预设")}</button>
        <button role="tab" aria-selected={source === "saved"} onClick={() => {setSource("saved"); setSearch("");}}>{tr("我的作品")}</button>
      </div>}
      <input ref={fileInput} type="file" aria-label={tr("导入")} accept=".json,application/json" className="visually-hidden" onChange={event => run(importFile(event.target.files?.[0]))}/>
      {embedded ? embedded.renderActions?.(actions) : <div className="lab-library-toolbar">
        <label className="lab-library-search"><input ref={searchInput} aria-label={tr(source === "presets" ? "搜索预设" : "搜索作品")} placeholder={tr(source === "presets" ? "搜索图案或灯效" : "搜索作品名称")} value={search} onChange={event => setSearch(event.target.value)}/><Search size={16} strokeWidth={1.5}/></label>
        {actions}
      </div>}
      {!embedded&&<LightingFilters kind={kind} onKind={value=>{setLocalKind(value);setLocalStyle('all');}} style={style} onStyle={setLocalStyle} presets={source==='presets'}/>}
      {source === "presets" ? <section className="lab-preset-library" aria-label={tr("默认预设")}>

        {!layout.length ? <Empty icon={<FolderOpen size={28}/>} title={tr("正在读取键盘布局")}>{tr("布局就绪后显示预设图案。")}</Empty> : matchingPresets.length ? <div className="lab-library-grid">{matchingPresets.map(preset => {
          const reason=triggerPlayReason(preset);
          return <article className="lab-library-item" key={preset.id}>
          {isTypingTrigger(preset.trigger)
            ? <div className="lab-library-art lab-library-reactive-art"><PresetKeyboard preset={preset} layout={layout} active={previewId === preset.id}/></div>
            : <button className="lab-library-art" disabled={transitionBlocked} aria-label={preset.audio ? (en?'Preview ':'预览')+tr(preset.name) : tr(`打开预设 ${tr(preset.name)}`)} onClick={() => preset.audio ? setPreviewId(previewId === preset.id ? undefined : preset.id) : openPreset(preset)}><PresetKeyboard preset={preset} layout={layout} active={previewId === preset.id}/></button>}
          <div className="lab-library-item-info"><div className="lab-library-item-meta"><h3>{tr(preset.name)}</h3><p>{lightingKindLabel(lightingPresetKind(preset),en)}{!preset.audio&&!preset.trigger&&' · '+tr(effectNames[preset.animation.effect] || preset.animation.effect)}</p></div><div className="lab-library-item-actions"><button className="lab-library-preview" title={tr(previewId === preset.id ? "停止页面预览" : "仅页面预览")} aria-pressed={previewId === preset.id} aria-label={tr(`${previewId === preset.id ? "停止页面预览" : "仅页面预览"} ${tr(preset.name)}`)} onClick={() => setPreviewId(previewId === preset.id ? undefined : preset.id)}>{previewId === preset.id ? <Pause size={14}/> : <Eye size={14}/>}<span>{previewId === preset.id ? (en?'Stop preview':'停止预览') : (en?'Preview':'预览')}</span></button><Button kind="ghost" disabled={transitionBlocked} onClick={() => openPreset(preset)} aria-label={preset.audio ? (en?'Rhythm settings for ':'律动设置 · ')+tr(preset.name) : tr(`使用预设 ${tr(preset.name)}`)}>{preset.audio?(en?'Rhythm settings':'律动设置'):tr("打开编辑")}</Button><Button className="lab-library-play-v8" icon={<Play size={14}/>} disabled={outputBlocked||transitionBlocked||Boolean(reason)} aria-describedby={outputReason?"library-play-reason":reason?`library-trigger-reason-${preset.id}`:undefined} onClick={()=>openPreset(preset,true)} aria-label={preset.audio ? (en?'Start rhythm for ':'开始律动 · ')+tr(preset.name) : tr(preset.trigger?`启用预设 ${tr(preset.name)} 的按键触发`:`播放预设 ${tr(preset.name)} 到键盘`)}>{playLabel??(preset.audio?(en?'Start rhythm':'开始律动'):tr(preset.trigger?"启用按键触发":"播放到键盘"))}</Button></div></div>
          {isTypingTrigger(preset.trigger) && (preset.trigger?.effect==='prism-chase'||previewId===preset.id) && <p className="lab-library-reactive-hint">{preset.trigger?.effect === 'prism-chase'
            ? tr('点中一个亮键让它换位，再点中任一亮键触发折光。')
            : en?'Click a key to try this effect.':'点一个键，预览它的灯效。'}</p>}
          {preset.audio && previewId===preset.id && <p className="lab-library-reactive-hint">{en?'Previewing a sample beat':'正在用模拟节拍预览'}</p>}
          <div className="library-options">
          {colorPanel((colorEdits[editKey(preset.id)]?catalog.find(base=>base.id===preset.id):preset)??preset,preset,true)}
          <details className="lab-preset-description"><summary>{tr("效果说明")}</summary><p>{tr(preset.description)}</p></details>
          </div>
          {reason&&<p id={`library-trigger-reason-${preset.id}`} className="lab-library-play-reason-v8">{reason}</p>}
        </article>;})}</div> : embedded?.hideEmpty?null:<div className="lab-library-empty-v6"><Empty title={tr("没有匹配的预设")} actions={<Button kind="primary" onClick={clearSearch}>{tr("清空搜索")}</Button>}>{tr("换个关键词或分类试试。")}</Empty></div>}
        <p className="lab-library-footnote">{tr(previewEffect === 'aurora-bloom'
          ? '点击预览键盘或按键，光晕会从对应按键扩散。'
          : previewEffect === 'cross' ? '等待按键 · 每次按键产生独立光波' : '页面预览仅在屏幕显示；播放到键盘后可继续编辑。')}</p>
      </section> : !state ? <Empty icon={<FolderOpen size={28}/>} title={tr("正在读取作品")}>{tr("作品库就绪后显示已保存的作品。")}</Empty> : filtered.length ? <><div className="lab-library-grid lab-saved-grid">{filtered.map(base => {
        const patch=colorEdits[editKey(base.id)];
        const scene=patch?sceneWithColors(base,patch):base;
        const reason=triggerPlayReason(scene);
        return <article key={scene.id} className="lab-library-item">
        <button className="lab-library-art" disabled={transitionBlocked} onClick={() => onInspect?onInspect(scene):onLoad(scene)} aria-label={tr(`打开作品 ${displayPresetName(scene.name,tr)}`)}><Keyboard modelId={getLayoutModel()} layout={layout} colors={thumbnailColors(scene,layout)} lightPreview={Boolean(scene.audio||scene.trigger)||scene.animation.effect !== "static"} mini/></button>
        <div className="lab-library-item-info"><div className="lab-library-item-meta"><span className="unified-kind">{lightingKindLabel(lightingPresetKind(scene),en)}</span><h3 translate="no">{displayPresetName(scene.name,tr)}</h3><p>{!scene.audio&&!scene.trigger&&tr(scene.animation.effect === "static" ? "绘制" : "动画")}{!scene.audio&&!scene.trigger && scene.animation.effect === "frames" ? tr(` · ${scene.animation.frames?.length || 0} 帧`) : ""}{scene.updatedAt ? `${scene.audio||scene.trigger?'':' · '}${new Date(scene.updatedAt).toLocaleDateString(dateLocale(),{month:"numeric",day:"numeric"})}` : ""}</p></div>
          <div className="lab-library-item-actions"><Button kind="ghost" disabled={transitionBlocked} onClick={() => onLoad(scene)}>{scene.audio?(en?'Rhythm settings':'律动设置'):(editLabel??tr("打开编辑"))}</Button><Button className="lab-library-play-v8" icon={<Play size={14}/>} disabled={outputBlocked||transitionBlocked||Boolean(reason)} aria-describedby={outputReason?"library-play-reason":reason?`library-trigger-reason-${scene.id}`:undefined} onClick={()=>playFromLibrary(scene)} aria-label={scene.audio?(en?'Start rhythm for ':'开始律动 · ')+displayPresetName(scene.name,tr):tr(scene.trigger?`启用作品 ${displayPresetName(scene.name,tr)} 的按键触发`:`播放作品 ${displayPresetName(scene.name,tr)} 到键盘`)}>{playLabel??(scene.audio?(en?'Start rhythm':'开始律动'):tr(scene.trigger?"启用按键触发":"播放到键盘"))}</Button><div className="lab-library-menu"><Button kind="ghost" className="icon-button" icon={<MoreHorizontal size={18}/>} aria-label={tr(`作品 ${displayPresetName(scene.name,tr)} 的更多操作`)} aria-expanded={menu === scene.id} disabled={busy} onClick={event=>openMenu(scene.id,event.currentTarget)} onKeyDown={event=>{if(event.key==="ArrowDown"||event.key==="ArrowUp"){event.preventDefault();openMenu(scene.id,event.currentTarget,event.key==="ArrowUp");}}}/>
          {menu === scene.id && <div className="lab-library-dropdown" role="menu" data-flip={menuFlip} aria-label={tr('作品操作')} onKeyDown={event=>{
            if(['ArrowDown','ArrowUp','Home','End'].includes(event.key)){event.preventDefault();const items=Array.from(event.currentTarget.querySelectorAll<HTMLButtonElement>('button:not([disabled])'));const index=items.indexOf(document.activeElement as HTMLButtonElement);const next=event.key==='Home'?0:event.key==='End'?items.length-1:(index+(event.key==='ArrowDown'?1:-1)+items.length)%items.length;items[next]?.focus();}
            else if(event.key==='Escape'||event.key==='Tab'){event.preventDefault();event.stopPropagation();closeMenu(true);}
          }}><button role="menuitem" disabled={busy} onClick={() => {dialogAnchor.current=menuAnchor.current;setFormError("");setRename(base); setName(displayPresetName(base.name,tr)); setMenu(undefined);}}><Pencil size={15}/>{tr("重命名")}</button><button role="menuitem" disabled={busy} onClick={() => {requestExport([scene],`${displayPresetName(scene.name,tr)}.json`); closeMenu(true);}}><Download size={15}/>{tr("导出作品")}</button><button role="menuitem" disabled={busy} className="danger-text" onClick={() => {dialogAnchor.current=menuAnchor.current;setFormError("");setDeleting(scene); setMenu(undefined);}}><Trash2 size={15}/>{tr("删除作品")}</button></div>}
          </div></div>
        </div>
        {colorPanel(base,scene)}
        {reason&&<p id={`library-trigger-reason-${scene.id}`} className="lab-library-play-reason-v8">{reason}</p>}
      </article>;})}</div><p className="lab-library-footnote">{tr(`${filtered.length} 个作品`)} · {getKeyboardProfile(getLayoutModel()).name}</p></> : embedded?.hideEmpty?null:<div className="lab-library-empty-v6"><Empty title={tr(search ? "没有找到作品" : "还没有保存的作品")} actions={search ? <Button kind="primary" onClick={clearSearch}>{tr("清空搜索")}</Button> : <Button kind="primary" disabled={transitionBlocked} onClick={onNew}>{tr("新建作品")}</Button>}>{tr(search ? "换一个名称，或清空搜索。" : "在「灯光创作」保存作品后，会显示在这里。")}</Empty></div>}
      {outputReason&&<p id="library-play-reason" className={embedded&&!embedded.renderActions?"visually-hidden":"lab-library-play-reason-v8"} role="status">{outputReason}</p>}
      {colorSave&&<Modal title={colorSave.copy?(en?'Save to my works':'存入我的作品'):(en?'Save colors':'保存配色')} width={424} busy={busy}
        initialFocus="input" returnFocus={dialogAnchor.current} onClose={()=>setColorSave(null)} footer={<>
          <Button kind="ghost" disabled={busy} onClick={()=>setColorSave(null)}>{tr('取消')}</Button>
          <Button kind="primary" busy={busy} disabled={!name.trim()} onClick={()=>run(saveColors())}>{tr('保存')}</Button></>}>
        <label className="form-field">{tr('作品名称')}<input aria-label={tr('作品名称')} value={name} maxLength={80} disabled={busy}
          onChange={event=>setName(event.target.value)} onKeyDown={event=>{if(event.key==='Enter'&&!event.nativeEvent.isComposing){event.preventDefault();run(saveColors());}}}/></label>
        {formError&&<p role="alert" className="overlay-field-error">{tr(formError)}</p>}
      </Modal>}
      {rename&&<Modal title={tr('重命名作品')} width={424} busy={busy} initialFocus="input" returnFocus={dialogAnchor.current} onClose={()=>setRename(null)} footer={<><Button kind="ghost" disabled={busy} onClick={()=>setRename(null)}>{tr('取消')}</Button><Button kind="primary" busy={busy} disabled={!name.trim()} onClick={()=>run(renameScene())}>{tr(busy?'保存中…':'保存名称')}</Button></>}>
        <label className="form-field">{tr('作品名称')}<input aria-label={tr('作品名称')} aria-invalid={!name.trim()} value={name} maxLength={80} disabled={busy} onChange={event=>{setName(event.target.value);setFormError('');}} onKeyDown={event=>{if(event.key==='Enter'&&!event.nativeEvent.isComposing){event.preventDefault();run(renameScene());}}}/></label>
        {!name.trim()&&<p className="overlay-field-error">{tr('请输入作品名称。')}</p>}
        <p className="muted">{tr('仅修改名称，图案和灯效保持原样。')}</p>
        {formError&&name.trim()&&<div className="overlay-error" role="alert"><CircleAlert/><span>{tr(formError)}</span></div>}
      </Modal>}
      {deleting&&<Modal title={tr('删除作品')} width={424} busy={busy} initialFocus="cancel" returnFocus={dialogAnchor.current} onClose={()=>setDeleting(null)} footer={<><Button kind="ghost" data-modal-cancel disabled={busy} onClick={()=>setDeleting(null)}>{tr('取消')}</Button><Button kind="danger" busy={busy} onClick={()=>run(deleteScene())}>{tr(busy?'删除中…':'删除作品')}</Button></>}>
        <p>{tr('删除「')}<span translate="no">{displayPresetName(deleting.name,tr)}</span>{tr('」？')}</p><p className="muted">{tr('该作品将从这台 Mac 的作品库移除。已导出的文件会保留。')}</p>
        {formError&&<div className="overlay-error" role="alert"><CircleAlert/><span>{tr(formError)}</span></div>}
      </Modal>}
    </section>
  );
}

export function PresetKeyboard({ preset, layout, active }: { preset: Preset | Scene; layout: Key[]; active: boolean }) {
  const thumbnail=useMemo(()=>thumbnailColors(preset,layout),[preset,layout]);
  const clickable = isTypingTrigger(preset.trigger);
  const typingConfig = useMemo(() => isTypingTrigger(preset.trigger)
    ? triggerPlaybackConfig(preset.trigger, preset.animation as Scene['animation'])
    : null, [preset]);
  // The clickable cover and the input handler must use the same live targets,
  // including the first paint and when keyboard preview is toggled.
  const targetRound = useMemo(() => typingConfig?.effect === 'prism-chase'
    ? createTypingEffect(layout, 'prism-chase') : null, [layout, typingConfig?.effect]);
  const firePreview = useRef<((code: string) => void) | null>(null);
  const [colors, setColors] = useState(() => targetRound && typingConfig ? targetRound.render(0, typingConfig) : thumbnail);
  const [reducedMotion,setReducedMotion] = useState(() => window.matchMedia('(prefers-reduced-motion: reduce)').matches);
  useEffect(() => {
    const media=window.matchMedia('(prefers-reduced-motion: reduce)');
    const update=() => setReducedMotion(media.matches);
    media.addEventListener('change',update);update();
    return () => media.removeEventListener('change',update);
  }, []);
  const peak = useMemo(() => lightingPeak(typingConfig||preset.audio?[thumbnail]:[preset.colors, ...(preset.animation.frames??[]).map(frame => frame.colors)]), [preset,typingConfig,thumbnail]);
  useLayoutEffect(() => {
    if (!active && !clickable) return;
    if (typingConfig) {
      const effect = targetRound ?? createTypingEffect(layout,typingConfig.effect);
      if (!effect) return;
      let frame: number | null = null;
      const stop = (reset = true) => {
        if (frame !== null) window.cancelAnimationFrame(frame);
        frame = null;
        if (reset) effect.clear();
      };
      const resetColors = () => setColors(active || targetRound ? effect.render(window.performance.now(), typingConfig) : thumbnail);
      resetColors();
      const update = (now: number) => {
        frame = null;
        setColors(effect.render(now, typingConfig));
        if (effect.activeWaves) frame = window.requestAnimationFrame(update);
      };
      if (effect.activeWaves) frame = window.requestAnimationFrame(update);
      const fire = (code: string) => {
        if (document.hidden || !effect.fire(code, window.performance.now())) return;
        if (frame === null) frame = window.requestAnimationFrame(update);
      };
      firePreview.current = fire;
      const releaseKeys = active ? watchLightingKeys(layout, (code, press) => {
        const target = press.target;
        if (clickable && (press.composing || (target instanceof HTMLElement && (
          target.isContentEditable || target.closest('input,textarea,select,[role=dialog]')
        )))) return;
        fire(code);
      }, true) : undefined;
      const hide = () => { if (document.hidden) { stop(); resetColors(); } };
      if (clickable) document.addEventListener('visibilitychange', hide);
      return () => {
        firePreview.current = null;
        releaseKeys?.();
        if (clickable) document.removeEventListener('visibilitychange', hide);
        stop(!targetRound);
      };
    }
    const start = window.performance.now();
    const audio = preset.audio ? createAudioPreview(layout,preset.audio) : null;
    const update = () => {
      const elapsed = window.performance.now() - start;
      setColors(audio ? audio.render(elapsed) : renderAnimation(preset.colors, preset.animation, elapsed, layout));
    };
    if (audio && reducedMotion) { setColors(thumbnail); return; }
    update();
    if (reducedMotion) return;
    const timer = window.setInterval(update, 60);
    return () => window.clearInterval(timer);
  }, [active, preset, layout, reducedMotion, clickable, typingConfig, thumbnail, targetRound]);
  const language = useLanguage();
  const modelId = getLayoutModel();
  const visibleColors = active || clickable ? colors : thumbnail;
  // The service polls at 20 Hz during playback. Redraw only the keyboards whose
  // colors, geometry or localized legends changed.
  return useMemo(() => {
    const clickKey = (index: number) => {
      const key = layout.find(key => key.index === index);
      if (key) firePreview.current?.(key.code);
    };
    return <Keyboard modelId={modelId} layout={layout} colors={visibleColors} lightPreview lightPreviewPeak={peak} mini
      onGameKey={clickable ? clickKey : undefined}/>;
  }, [modelId, layout, visibleColors, peak, clickable, language]);
}
