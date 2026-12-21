import { installControlMotion } from "./control-motion";
import { GlassLens } from "./third-party/liquid-glass/glass-lens";
import {displayPresetName} from '../../shared/preset-names.mjs';
import {getKeyboardProfile,isKeyboardModel} from '../../shared/keyboard-models.mjs';
import {getLayoutModel} from '../../shared/layout.mjs';
import {nativeLightingOnly} from '../../shared/device-status.mjs';
import {deriveConnectionDisplay} from '../../shared/connection-display.mjs';
import {friendlyConnectionError,keyRecoveryProblem} from './KeyRecoveryPanel';
import {connectionCopy,connectionHeader,connectionSidebar,presentConnectionDisplay} from './connection-copy-v7';
import './connection-display-v7.css';
import './library-play-edit-v8.css';
import { parseDraftRecord } from './draftPersistence';
import { t as tr } from "./i18n";
import { useCallback, useEffect, useLayoutEffect, useRef, useState } from "react";
import {useCodexKeys,nativeCodexRequest} from './codexKeys';
import {
  CircleAlert,
  ChevronDown,
  ScanLine,
  SquareTerminal,
  Folder,
  Keyboard,
  Gamepad2,
  AudioLines,
  Lightbulb,
  PanelLeft,
} from "lucide-react";
import { useAirApi } from "./api";
import { FeedbackToast } from "./FeedbackToast";
import {audioPending} from './audioPending';
import {AudioPanel} from "./AudioPanel";
import {AudioPendingNotice} from './AudioPendingNotice';
import { NativeLighting } from "./NativeLighting";
import { Studio } from "./Studio";
import {AILighting,type LightingDesignDraft} from './AILighting';
import {AirPainting,type AirDrawing} from './AirPainting';
import { UnifiedLibrary, type LibraryFilter } from './UnifiedLibrary';
import type { WorkSource } from './music/MusicWorks';
import {PhoneTrackpad} from "./PhoneTrackpad";
import {ControlDeckSettings} from "./ControlDeck";
import { FeatureCenter,features,LabSymbol } from './FeatureCenter';
import { sidebarFeatures,type FeatureId } from '../../shared/sidebar-features.mjs';
import type { MusicEntry } from './music/MusicLab';
import {prepareMusicLibraryAction} from './music/persistence';
import { Codex } from "./Codex";
import { ClaudeCode } from "./ClaudeCode";
import { agentSource } from "./AgentSourceSwitch";
import { Device } from "./Device";
import {SmartSelectionPage} from "./MySelectionCommands";
import {MusicLab} from "./music/MusicLab";
import {TypingSounds} from "./TypingSounds";
import { Settings } from "./Settings";
import {availableFirmwareUpdate} from '../../shared/firmware-onboarding.mjs';
import './update-notices.css';
import {KeyboardConnectionNotice} from "./KeyboardConnectionNotice";
import { KeyboardModuleContext } from "./Keyboard";
import { StartupGuide } from "./StartupGuide";
import { useTriggerKeys } from "./TriggerPanel";
import { Button, Modal, run, ModeSymbol } from "./primitives";
import { presets } from "./presets";
import { applyArtworkAppearance } from "../../shared/render-animation.mjs";
import { isTypingTrigger, triggerPlaybackConfig, typingEffectHasLight } from "../../shared/trigger.mjs";
import { blankColors, DEFAULT_ANIMATION } from "./types";
import type { Scene, StudioMode } from "./types";
import {useLanguage, setLanguage} from "./i18n";
import {DragConvertLab} from './DragConvertLab';
import {VoiceInput} from './VoiceInput';
import {AssistSettings} from './AssistSettings';
import {EggOne} from './EggOne';
import {KeyBuddySettings} from './KeyBuddySettings';
import {DesktopToolsSettings} from './DesktopToolsSettings';
import {ScreenReplay} from './ScreenReplay';
import {ColorPicker} from './ColorPicker';
import {DockScenes} from './DockScenes';
import {VoiceControl} from './VoiceControl';
import type {VoicePage} from './voice-control-actions';
import {KeyboardPocketLab} from './KeyboardPocketLab';

type Page = "egg-one" | "phone-trackpad" | "control-deck" | "key-buddy" | "desktop-shelf" | "screen-awareness" | "smart-clipboard" | "screen-replay" | "color-picker" | "dock-scenes" | "voice-input" | "features" | "keyboard-pocket" | "drag-convert" | "music" | "typing-sounds" | "selection-question" | "studio" | "library" | "codex" | "device" | "settings" | "game" | "audio" | "offline";
const cloneScene = (scene: Scene): Scene => JSON.parse(JSON.stringify(scene));
const modeForScene = (scene: Scene): StudioMode =>
  scene.trigger ? "trigger" : scene.animation.effect === "static" ? "paint" : "animation";
const sceneSignature = (scene: Scene) => JSON.stringify([
  scene.name, scene.colors.map(color => color.toLowerCase()), scene.animation.effect,
  scene.animation.direction, scene.animation.speed, scene.animation.loop, scene.animation.hueShift ?? 0, scene.animation.colorOverride?.toLowerCase() ?? null, scene.animation.colorMode,scene.animation.color,scene.animation.palette,scene.animation.brightness ?? 100, scene.animation.airPaint, scene.animation.frameBlend,
  (scene.animation.frames ?? []).map(frame => [frame.colors.map(color => color.toLowerCase()), Math.round(frame.duration), frame.airPaintRange]),
  scene.trigger ? Object.entries(scene.trigger).sort(([left],[right])=>left.localeCompare(right))
    .map(([key,value])=>[key,key==='color'&&typeof value==='string'?value.toLowerCase():value]) : null,
]);
type LibraryPlayRequest = { id: string; scene: Scene; action: 'open' | 'new'; context: string; generation: number; navigation: number; restoreKey?: string; saved?: boolean };
// Sidebar rows move vertically within a single scroll region.
function prepareSelection(event: React.MouseEvent<HTMLDivElement>) {
  if (!(event.target instanceof Element)) return;
  const target=event.target.closest('.sidebar nav button');
  const group=target?.parentElement;
  if (!(target instanceof HTMLButtonElement) || target.disabled || !group || window.matchMedia('(prefers-reduced-motion: reduce)').matches) return;
  const active=group.querySelector(':scope > button.active');
  if (!active || active===target) return;
  const from=active.getBoundingClientRect(),to=target.getBoundingClientRect(),clip=group.getBoundingClientRect();
  if (!from.width || !to.width || from.top<clip.top || from.bottom>clip.bottom) return;
  target.style.setProperty('--start-y',((from.top+from.bottom-to.top-to.bottom)/2)+'px');
  target.dataset.glide='';
  window.setTimeout(()=>{delete target.dataset.glide;},320);
}
// Moving focus must not start a tool or change the keyboard output. Return/Space confirms.
function moveNavigationFocus(event: React.KeyboardEvent<HTMLDivElement>) {
  if (event.defaultPrevented || event.altKey || event.metaKey || event.ctrlKey || event.shiftKey ||
      event.nativeEvent.isComposing || !(event.target instanceof HTMLButtonElement)) return;
  const current=event.target;
  const region=current.closest<HTMLElement>('.sidebar,.lab-segments');
  if (!region) return;
  const vertical=region.classList.contains('sidebar');
  const offset=event.key===(vertical?'ArrowDown':'ArrowRight') ? 1 :
    event.key===(vertical?'ArrowUp':'ArrowLeft') ? -1 : 0;
  if (!offset) return;
  const items=Array.from(region.querySelectorAll<HTMLButtonElement>('button:not(:disabled)'))
    .filter(node=>node.getClientRects().length);
  const at=items.indexOf(current);
  if (at<0) return;
  event.preventDefault();
  items[(at+offset+items.length)%items.length].focus();
}

export default function App() {
  useEffect(installControlMotion, []);
  const language=useLanguage();
  const [deckEntry,setDeckEntry]=useState({kind:"cards",serial:0});
  const [draftSession, setDraftSession] = useState(0);
  const [settingsTab, setSettingsTab] = useState<"general"|"lighting"|"permissions"|"updates"|"about"|"ai">("general");
  useEffect(()=>{
    const navigate=(event:Event)=>{
      const target=(event as CustomEvent<string>).detail;
      if(target === "ai" || target === "lighting" || target === "permissions" || target === "updates" || target === "about" || target === "general") {setSettingsTab(target);setPage("settings");}
      else if(["control-deck","control-deck-ai","control-deck-bind"].includes(target)||typeof target==="string"&&target.startsWith("control-deck-card-")) {
        setDeckEntry(previous=>({kind:target==="control-deck-ai"?"ai":target==="control-deck-bind"?"binding":target.startsWith("control-deck-card-")?target:"cards",serial:previous.serial+1}));setPage("control-deck");
      }
      else if(features.some(f=>f.id===target))setPage(target as FeatureId);
      else if(target === "key-buddy" || target === "desktop-shelf" || target === "screen-awareness" || target === "smart-clipboard" || target === "screen-replay" || target === "color-picker" || target === "dock-scenes" || target === "voice-input" || target === "drag-convert" || target === "keyboard-pocket"){setPage(target);}
      else if(target === "device" || target === "library")setPage(target);
    };
    window.addEventListener("nuphylab:navigate",navigate);
    return()=>window.removeEventListener("nuphylab:navigate",navigate);
  },[]);
  const [studioMode, setStudioMode] = useState<StudioMode|'ai-lighting'|'air-paint'>("paint");
  const [airDrawing,setAirDrawing] = useState<AirDrawing>({brush:'comet',color:'#dc1210'});
  const [lightingDesign,setLightingDesign] = useState<LightingDesignDraft>({prompt:''});
  const [focusCodexColors,setFocusCodexColors] = useState(false);
  const [libraryFilter,setLibraryFilter] = useState<LibraryFilter>('all');
  const [librarySource,setLibrarySource] = useState<WorkSource>('presets');
  const [musicEntry,setMusicEntry] = useState<MusicEntry|null>(null);
  const [featureBusy,setFeatureBusy] = useState(false);
  const featureLock=useRef(false),initialNavigation=useRef(false),navigationEpoch=useRef(0);
  const editorOutput=useRef<{id:string;scene:Scene;context:string}|null>(null);
  function releaseEditorOutput(id:string){
    void command({op:'endEditorLighting',editorId:id},{silent:true}).catch(()=>{});
  }
  function setPage(next:Page){
    navigationEpoch.current++;
    if(next!=='studio'&&editorOutput.current){
      releaseEditorOutput(editorOutput.current.id);
      editorOutput.current=null;
    }
    if(next==='library')setLibrarySource('presets');
    commitPage(next);
  }
  const sidebarNav=useRef<HTMLElement>(null);
  const [compactSidebar, setCompactSidebar] = useState(false);
  const [page, commitPage] = useState<Page>("studio"),
    [draft, setDraft] = useState<Scene>({
      name: "一颗小心意",
      colors: blankColors(),
      animation: { ...DEFAULT_ANIMATION },
    }),
    [draftReady, setDraftReady] = useState(false),
    [draftModel, setDraftModel] = useState<string | null>(null);
  const [toast, setToast] = useState<{
      id: number;
      message: string;
      kind: "error" | "success";
    } | null>(null),
    [saveOpen, setSaveOpen] = useState(false),
    [saveName, setSaveName] = useState(""),
    [saveBusy, setSaveBusy] = useState(false),
    [saveError,setSaveError] = useState(""),
    [checkingService,setCheckingService]=useState(false),
    [saveCopy, setSaveCopy] = useState(false);
  const [libraryPlayBusy,setLibraryPlayBusy] = useState(false);
  const [draftTransitionBusy,setDraftTransitionBusy] = useState(false);
  const transitionLock=useRef<string|null>(null);
  const blockedDraftKeys=useRef(new Set<string>());
  const untouchedNewDraft=useRef<{model:string;signature:string}|null>(null);
  const setStudioDraft=useCallback<typeof setDraft>((next)=>{
    // Any Studio edit permanently consumes this provenance, including undo
    // or a later clear that happens to return to the same scene signature.
    untouchedNewDraft.current=null;setDraft(next);
  },[]);
  const [draftStorageIssue,setDraftStorageIssue]=useState<{model:string;kind:'read'|'write'}|null>(null);
  const [pendingLibraryPlay,setPendingLibraryPlay] = useState<LibraryPlayRequest|null>(null);
  const [guardSaveName,setGuardSaveName] = useState('');
  const libraryPlayRequest = useRef<LibraryPlayRequest|null>(null),libraryPlayGeneration=useRef(0);
  const directLibraryPlay = useRef<string|null>(null);
  const notify = useCallback(
    (message: string, kind: "error" | "success" = "error") =>
      setToast({ id: Date.now(), message, kind }),
    [],
  );
  // Other pages only need connection and settings updates, even during playback.
  const showLiveFrames = ['studio','offline','audio','game','codex','device'].includes(page);
  const { state, layout, serviceError, command, readState, refresh, exiting } = useAirApi(notify, showLiveFrames);
  const addedFeatures=sidebarFeatures(state?.settings.sidebarFeatures);
  const persistFeatures=async(change:FeatureId[]|((current:FeatureId[])=>FeatureId[]),check?:()=>void)=>{
    if(featureLock.current||!state||exiting||serviceError)return false;
    featureLock.current=true;setFeatureBusy(true);
    try{
      await nativeCodexRequest({kind:'prepareSidebarFeatures'});
      const next=typeof change==='function'?change(sidebarFeatures((await readState()).settings.sidebarFeatures)):change;
      check?.();
      await command({op:'settings',settings:{sidebarFeatures:next}},{silent:true});
      await nativeCodexRequest({kind:'sidebarFeaturesChanged'});
      return true;
    }
    catch(error){notify(language==='en'?'Could not save your sidebar. Please try again.':'侧栏设置未能保存，请重试。');return false;}
    finally{featureLock.current=false;setFeatureBusy(false);}
  };
  const ensureFeature=async(id:FeatureId)=>addedFeatures.includes(id)||await persistFeatures([...addedFeatures,id]);
  const toggleFeature=async(id:FeatureId)=>{
    const epoch=navigationEpoch.current;
    const next=addedFeatures.includes(id)?addedFeatures.filter(value=>value!==id):[...addedFeatures,id];
    if(await persistFeatures(next)){if(epoch===navigationEpoch.current&&(page===id||id==='studio'&&['audio','offline'].includes(page)))setPage('features');}
  };
  const voiceMembership=async(id:FeatureId,add:boolean,check:()=>void)=>{
    const epoch=navigationEpoch.current;
    const success=await persistFeatures(current=>add?(current.includes(id)?current:[...current,id]):current.filter(item=>item!==id),check);
    if(!success||sidebarFeatures((await readState()).settings.sidebarFeatures).includes(id)!==add)
      throw new Error(language==='en'?'The sidebar change could not be confirmed.':'侧栏更改尚未确认。');
    if(!add&&epoch===navigationEpoch.current&&(page===id||id==='studio'&&['audio','offline'].includes(page)))setPage('features');
  };
  function voiceNavigate(destination:string){
    const [id,tab]=destination.split('.');
    if(id==='settings'&&tab)setSettingsTab(tab as typeof settingsTab);
    if(id==='studio'&&tab)setStudioMode(tab as typeof studioMode);
    if(id==='library')setLibraryFilter((tab as LibraryFilter)||'all');
    if(id==='music'&&page!=='music')setMusicEntry(null);
    setPage(id as VoicePage);
  }
  const editMusic=async(entry:MusicEntry)=>{const epoch=++navigationEpoch.current;try{await prepareMusicLibraryAction();if(epoch!==navigationEpoch.current)return;if(await ensureFeature('music')&&epoch===navigationEpoch.current){setMusicEntry(entry);setPage('music');}}catch(error){notify(language==='en'?'Save your current music project before opening another work.':'请先完成当前演奏的保存，再打开其他作品。');}};
  const loadFromLibrary=async(scene:Scene,create=false)=>{
    if(directLibraryPlay.current||libraryPlayRequest.current||saveLock.current||transitionLock.current)return;
    const epoch=++navigationEpoch.current,generation=libraryPlayGeneration.current;
    if (!await ensureFeature('studio') || epoch !== navigationEpoch.current || generation !== libraryPlayGeneration.current) return;
    if (!scene.audio) {load(scene,{create});return;}
    try {
      await applyLibraryAudio(scene.audio);
      if(epoch===navigationEpoch.current && generation===libraryPlayGeneration.current)setPage('audio');
    } catch(error){notify(error instanceof Error?error.message:'操作失败');}
  };
  const browseMusic=()=>{setLibraryFilter('music');setPage('library');};
  useEffect(()=>{if(state&&!initialNavigation.current){initialNavigation.current=true;if(state.playback.editorId)releaseEditorOutput(state.playback.editorId);if(navigationEpoch.current===0&&!sidebarFeatures(state.settings.sidebarFeatures).includes('studio'))setPage('features');}},[state]);
  const modelId = isKeyboardModel(state?.device.modelId) ? state.device.modelId : getLayoutModel();
  const nativeOnly = nativeLightingOnly(state);
  const connectionDisplay=presentConnectionDisplay(deriveConnectionDisplay({state,serviceError,canvasModelId:layout.length ? modelId : null,keyRecoveryProblem:keyRecoveryProblem(state)}));
  const libraryPlayContext=`${modelId}:${state?.device.connectionSessionId ?? ''}:${Boolean(state?.device.connected)}`;
  const canLibraryPlay=layout.length>0 && !serviceError && !exiting && Boolean(state?.device.connected) && state?.device.readOnly !== true
    && state?.device.capabilities?.perKey !== false && state?.firmware?.compatible !== false;
  const latestLibraryContext=useRef({context:libraryPlayContext,canPlay:canLibraryPlay});
  latestLibraryContext.current={context:libraryPlayContext,canPlay:canLibraryPlay};
  const latestDraftContext=useRef(`${modelId}:${draftSession}`);
  latestDraftContext.current=`${modelId}:${draftSession}`;
  useEffect(()=>{
    libraryPlayGeneration.current++;
    libraryPlayRequest.current=null;directLibraryPlay.current=null;
    setPendingLibraryPlay(null);setLibraryPlayBusy(false);
  },[libraryPlayContext,Boolean(serviceError),exiting]);
  const draftKey = (model: string) => model === "air75-v3" ? "air-studio-draft-v1" : `nuphylab-draft-${model}-v1`;
  useEffect(()=>{if(page!=="codex")setFocusCodexColors(false);},[page]);
  useCodexKeys(state,command,notify);
  useEffect(()=>{const value=state?.settings.language;if(value === "en" || value === "zh-CN") setLanguage(value);},[state?.settings.language]);
  useEffect(()=>{
    if (!state?.settings.lightIdleMs) return;
    let last = -Infinity;
    const activity=()=>{if(performance.now()-last<250)return;last=performance.now();void command({op:"lightActivity"}).catch(()=>{});};
    window.addEventListener("pointerdown",activity);window.addEventListener("keydown",activity);
    return ()=>{window.removeEventListener("pointerdown",activity);window.removeEventListener("keydown",activity);};
  },[state?.settings.lightIdleMs,command]);
  useTriggerKeys(state, command, layout);
  useEffect(()=>{
    const show=(event:Event)=>{const value=(event as CustomEvent<{message:string;kind?:'success'|'error'}>).detail;if(value?.message)notify(value.message,value.kind??'success');};
    window.addEventListener('nuphylab:notify',show);return()=>window.removeEventListener('nuphylab:notify',show);
  },[notify]);
  useEffect(() => {
    if (!layout.length || draftModel === modelId) return;
    untouchedNewDraft.current=null;
    let restored = { ...presets(layout)[0], animation: { ...DEFAULT_ANIMATION } };
    setDraftStorageIssue(null);
    try {
      const saved = localStorage.getItem(draftKey(modelId));
      if (saved !== null) restored = parseDraftRecord(saved,modelId);
      blockedDraftKeys.current.delete(draftKey(modelId));
    } catch {
      blockedDraftKeys.current.add(draftKey(modelId));
      setDraftStorageIssue({model:modelId,kind:'read'});
    }
    setDraft(restored);
    setStudioMode(current=>current==='ai-lighting'||current==='air-paint'?current:modeForScene(restored));
    setDraftReady(true);
    setDraftModel(modelId);
    setSaveOpen(false);
    setDraftSession((value) => value + 1);
  }, [layout, modelId, draftModel]);
  const writeLocalDraft = (model:string,scene:Scene) => {
    if(blockedDraftKeys.current.has(draftKey(model)))return;
    try {
      localStorage.setItem(draftKey(model), JSON.stringify(scene));
      setDraftStorageIssue(current=>current?.model===model?null:current);
    } catch { setDraftStorageIssue({model,kind:'write'}); }
  };
  useEffect(() => {
    if (draftReady && draftModel === modelId)
      writeLocalDraft(modelId,draft);
  }, [draft, draftReady, draftModel, modelId]);
  const saveAttemptId=useRef<string|null>(null),saveLock=useRef(false);
  useEffect(()=>{saveAttemptId.current=null;},[draftSession,modelId]);
  const openSave = () => {
    setSaveError("");
    setSaveName(displayPresetName(draft.name,tr));
    setSaveCopy(false);
    setSaveOpen(true);
  };
  const persistDraft = async (name: string, copy = false):Promise<Scene|null> => {
    if(saveLock.current)return null;
    if(!name.trim()){setSaveError('请输入作品名称。');return null;}
    saveLock.current=true;setSaveError('');setSaveBusy(true);
    const context=latestDraftContext.current,newIdentity=copy||!draft.id;
    const scene:Scene={...cloneScene(draft),name:name.trim(),id:newIdentity?(saveAttemptId.current??=crypto.randomUUID()):draft.id,...(copy?{createdAt:undefined,updatedAt:undefined}:{})};
    try {
      const raw=await command({op:'saveScene',scene},{silent:true}) as {savedScene?:Scene;scene?:Scene;id?:string}|undefined;
      saveAttemptId.current=null;
      return raw?.savedScene??raw?.scene??{...scene,id:raw?.id??scene.id};
    }catch(error){
      const current=await readState().catch(()=>null);
      const saved=current?.scenes.find(item=>item.id===scene.id);
      if(saved&&sceneSignature(saved)===sceneSignature(scene)){saveAttemptId.current=null;return saved;}
      if(latestDraftContext.current===context)setSaveError(tr(current?'未能完成保存。已保留名称和画布，请重试。':'暂时无法确认保存结果。名称和画布已保留，重试不会重复创建作品。')+(error instanceof Error?` ${tr(error.message)}`:''));
      return null;
    }finally{saveLock.current=false;setSaveBusy(false);}
  };
  const acceptSavedDraft = (source:Scene,saved:Scene) => {
    // A connection failure may close the guard while a save is still pending.
    // Keep later edits, but attach the acknowledged ID so a retry updates that work.
    setDraft(current=>sceneSignature(current)===sceneSignature(source)?saved:{
      ...current,id:saved.id,createdAt:saved.createdAt??current.createdAt,updatedAt:saved.updatedAt??current.updatedAt,
    });
  };
  const save = async () => {
    const context=latestDraftContext.current,source=cloneScene(draft);
    const saved=await persistDraft(saveName,saveCopy);
    if(!saved||latestDraftContext.current!==context)return;
    acceptSavedDraft(source,saved);setSaveOpen(false);notify('作品已保存到这台 Mac','success');
  };
  const finishLibraryPlay = (id: string|null) => {
    if(!id||libraryPlayRequest.current?.id!==id)return;
    libraryPlayRequest.current=null;setPendingLibraryPlay(null);setLibraryPlayBusy(false);
  };
  const applyLibraryAudio = async (visual:NonNullable<Scene['audio']>) => {
    audioPending.setClient({command, readState});
    audioPending.changeAudio({...visual,palette:visual.palette??null});
    await audioPending.flushAudio();
  };
  const sendLibraryScene = async (scene:Scene,editorId?:string,session=editorId?state?.device.connectionSessionId:undefined) => {
    const {colors,animation,trigger}=scene;
    const editor={...(editorId?{editorId}:{}),...(session?{connectionSessionId:session}:{})};
    if(trigger){
      const appearance=applyArtworkAppearance(colors,animation,layout);
      const config=triggerPlaybackConfig(trigger,animation);
      const lit = isTypingTrigger(config) ? typingEffectHasLight(config)
        : layout.some(key => appearance[key.index] && appearance[key.index].toLowerCase() !== '#000000');
      if(lit){await command({op:'triggerArm',colors:appearance,trigger:config,...editor},{silent:true});return;}
      // An unlit trigger is editable. Show its unlit state without arming it.
      if(editorId){await command({op:'preview',colors:colors.map(()=>'#000000'),...editor},{silent:true});return;}
      throw new Error((animation.brightness??100)===0?'作品亮度为 0%，调高后可启用按键触发。':'当前设置下图案没有亮起的按键，请调整颜色或作品亮度。');
    }
    const still=animation.effect==='static';
    await command({op:still?'preview':'play',colors:still?applyArtworkAppearance(colors,animation,layout):colors,animation,...editor},{silent:true});
  };
  const adoptLibraryPlay = async (request:LibraryPlayRequest) => {
    if(libraryPlayRequest.current?.id!==request.id || request.generation!==libraryPlayGeneration.current
      || request.context!==latestLibraryContext.current.context || transitionLock.current)return;
    if(request.navigation!==navigationEpoch.current){finishLibraryPlay(request.id);return;}
    transitionLock.current=request.id;setDraftTransitionBusy(true);
    const playOnOpen=!request.restoreKey&&request.action==='open'&&latestLibraryContext.current.canPlay;
    try {
      if(playOnOpen)await sendLibraryScene(request.scene,request.id);
      else if(request.action==='new'&&state&&(state.playback.mode!=='idle'||state.game.status!=='idle'||state.device.armed))await command({op:'stop'},{silent:true});
      if(libraryPlayRequest.current?.id!==request.id || request.generation!==libraryPlayGeneration.current
        || request.context!==latestLibraryContext.current.context || request.navigation!==navigationEpoch.current){
        if(playOnOpen)releaseEditorOutput(request.id);
        finishLibraryPlay(request.id);return;
      }
      if(request.restoreKey){blockedDraftKeys.current.delete(request.restoreKey);setDraftStorageIssue(null);}
      untouchedNewDraft.current=request.action==='new'&&!request.restoreKey
        ?{model:modelId,signature:sceneSignature(request.scene)}:null;
      setDraft(request.scene);setStudioMode(modeForScene(request.scene));
      setDraftSession(value=>value+1);setPage(nativeOnly?'offline':'studio');setSaveError('');finishLibraryPlay(request.id);
      editorOutput.current=playOnOpen?{id:request.id,scene:request.scene,context:request.context}:null;
    } catch(error){
      if(playOnOpen)releaseEditorOutput(request.id);
      const message=tr(request.saved?(request.action==='new'?'当前草稿已保存，但新建尚未完成。当前画布未替换，请重试。':'当前草稿已保存，但打开尚未完成。当前画布未替换，请重试。'):'未能切换作品，当前草稿已保留，请重试。')+(error instanceof Error?` ${tr(error.message)}`:'');
      if(libraryPlayRequest.current?.id===request.id){
        if(pendingLibraryPlay)setSaveError(message);else{notify(message);finishLibraryPlay(request.id);}
      }
    } finally {if(transitionLock.current===request.id){transitionLock.current=null;setDraftTransitionBusy(false);}}
  };
  const playLibraryScene = async (scene:Scene) => {
    if(directLibraryPlay.current||libraryPlayRequest.current||saveLock.current||!canLibraryPlay)return;
    const id=crypto.randomUUID(),context=libraryPlayContext,generation=libraryPlayGeneration.current;
    const epoch=navigationEpoch.current;
    directLibraryPlay.current=id;setLibraryPlayBusy(true);
    try {
      if(!await ensureFeature('studio'))return;
      if(generation!==libraryPlayGeneration.current||context!==latestLibraryContext.current.context||!latestLibraryContext.current.canPlay)return;
      if(scene.audio){
        await applyLibraryAudio(scene.audio);
        const current = await readState();
        if(epoch!==navigationEpoch.current || generation!==libraryPlayGeneration.current ||
            context!==latestLibraryContext.current.context || !latestLibraryContext.current.canPlay ||
            state?.device.connectionSessionId!==current.device.connectionSessionId)return;
        setPage('audio');
        if(!current.audio?.available)throw new Error('请在 NuPhy Lab 桌面应用中使用声音律动');
        if(!current.audio.active)await command({op:'audioStart',connectionSessionId:current.device.connectionSessionId},{silent:true});
      }else await sendLibraryScene(scene);
    }catch(error){
      if(generation===libraryPlayGeneration.current&&context===latestLibraryContext.current.context)
        notify(error instanceof Error?error.message:'操作失败');
    }finally{
      if(directLibraryPlay.current===id){directLibraryPlay.current=null;setLibraryPlayBusy(false);}
    }
  };
  const saveThenLibraryPlay = async () => {
    const request=libraryPlayRequest.current;
    if(!request||saveLock.current)return;
    if(request.saved){await adoptLibraryPlay(request);return;}
    const context=latestDraftContext.current,source=cloneScene(draft);
    const saved=await persistDraft(draft.name.trim()?draft.name:guardSaveName);
    if(!saved||context!==latestDraftContext.current)return;
    acceptSavedDraft(source,saved);notify('作品已保存到这台 Mac','success');
    request.saved=true;
    if(pendingLibraryPlay)setPendingLibraryPlay({...request});
    if(libraryPlayRequest.current?.id===request.id)await adoptLibraryPlay(request);
  };
  const load = (scene: Scene, options?:{create?:boolean;restoreKey?:string}) => {
    if(directLibraryPlay.current||libraryPlayRequest.current||saveLock.current)return;
    const request:LibraryPlayRequest={id:crypto.randomUUID(),scene:cloneScene(scene),action:options?.create?'new':'open',context:libraryPlayContext,generation:libraryPlayGeneration.current,navigation:navigationEpoch.current,restoreKey:options?.restoreKey};
    libraryPlayRequest.current=request;setLibraryPlayBusy(true);setSaveError('');
    const saved=draft.id?state?.scenes.find(item=>item.id===draft.id):undefined;
    const untouchedNew=draftReady&&draftModel===modelId&&!draftStorageIssue&&!serviceError
      &&!blockedDraftKeys.current.has(draftKey(modelId))&&untouchedNewDraft.current?.model===modelId
      &&untouchedNewDraft.current.signature===sceneSignature(draft);
    if((!saved||sceneSignature(saved)!==sceneSignature(draft))&&!untouchedNew){
      setGuardSaveName(draft.name);setPendingLibraryPlay(request);
    }else run(adoptLibraryPlay(request));
  };
  const retryDraftRead = () => {
    try {
      const raw=localStorage.getItem(draftKey(modelId));
      if(raw===null)throw new Error('Missing draft');
      load(parseDraftRecord(raw,modelId),{restoreKey:draftKey(modelId)});
    } catch {notify('暂时无法读取本机草稿。原记录已保留，请重试读取。');}
  };
  const creative = ["studio", "audio", "offline"].includes(page);
  const showDesign = (page==='studio'||page==='offline') && studioMode==='ai-lighting';
  const showAirPaint = (page==='studio'||page==='offline') && studioMode==='air-paint';
  const tabs = nativeOnly && page!=='offline' && page!=='audio'
    ? [['stock','原生灯效'],['ai-lighting','AI 灯效'],['air-paint','空中光绘']] as const
    : [['paint','绘制'],['animation','动画'],['trigger','按键触发'],['audio','声音律动'],['ai-lighting','AI 灯效'],['air-paint','空中光绘']] as const;
  const activeTab = page==='audio'?'audio':showDesign?'ai-lighting':showAirPaint?'air-paint':nativeOnly&&page!=='offline'?'stock':studioMode;
  function selectStudioTab(id:typeof tabs[number][0]) {
    if (id==='audio') {setPage('audio');return;}
    if ((id==='ai-lighting'||id==='air-paint') && editorOutput.current) {
      releaseEditorOutput(editorOutput.current.id);editorOutput.current=null;
    }
    setStudioMode(id==='stock'?'paint':id);
    setPage(nativeOnly && id!=='stock' && id!=='ai-lighting' && id!=='air-paint'?'offline':'studio');
  }
  useLayoutEffect(()=>{window.scrollTo(0,0);},[page]);
  useEffect(()=>{
    // Keep an entry opened from Feature Center visible in a long sidebar.
    sidebarNav.current?.querySelector<HTMLElement>('[aria-current="page"]')?.scrollIntoView?.({block:'nearest'});
  },[page,compactSidebar]);
  const pageFeature=features.find(item=>item.id===(creative?'studio':page));
  const pageTitle=pageFeature ? (language==='en' ? pageFeature.en : pageFeature.zh)
    : page==='features' ? (language==='en' ? 'Feature Center' : '功能中心')
    : tr(page==='settings' ? '设置' : '设备');
  return (
    <KeyboardModuleContext.Provider value={state?.settings.airTopRightModule === "keycap" ? "keycap" : "rotary"}>
    <div className="app-shell lab-v5" onClickCapture={prepareSelection} onKeyDown={moveNavigationFocus} data-page={page} data-sidebar={compactSidebar?"icons":"full"} data-native={Boolean((window as Window & {webkit?:unknown}).webkit)}>
      <aside className="sidebar" id="lab-sidebar">
        <div className="window-lights" aria-hidden="true"><i/><i/><i/></div>
        <div className="brand"><img className="brand-symbol" src="/nuphy-studio.png" alt="" width={32} height={32}/><span>NuPhy Lab</span></div>
        <nav ref={sidebarNav} className="feature-sidebar-nav" aria-label={tr("主导航")}>
          {addedFeatures.map(id=>{const feature=features.find(item=>item.id===id)!;const active=id==='studio'?creative:page===id;const label=language==='en'?feature.en:feature.zh;return <button key={id} aria-label={label} title={label} className={active?'active':''} aria-current={active?'page':undefined} onClick={()=>{if(id==='music')setMusicEntry(null);if(id==='library')setLibraryFilter('all');setPage(id);}}><LabSymbol name={id}/><span>{label}</span></button>;})}
        </nav>
        <div className="sidebar-bottom">
          <nav aria-label={language==='en'?'Feature Center':'功能中心'}><button title={language==='en'?'Feature Center':'功能中心'} aria-label={language==='en'?'Feature Center':'功能中心'} className={'feature-center-link '+(page==='features'?'active':'')} aria-current={page==='features'?'page':undefined} onClick={()=>setPage('features')}><LabSymbol name="features"/><span>{language==='en'?'Feature Center':'功能中心'}</span></button></nav>
          <div className="sidebar-output sidebar-output-v7" role="status" data-connection-state={connectionDisplay.stateId}><i className="output-mark" aria-hidden="true"><AudioLines size={16}/></i><span>{connectionCopy({zh:'键盘输出',en:'Keyboard output'})}</span><strong title={connectionSidebar(connectionDisplay)}>{connectionSidebar(connectionDisplay)}</strong></div>
          <nav aria-label={tr("设备与设置")}>
            <button aria-label={tr("设备")} title={tr("设备")} className={page === "device" ? "active" : ""} aria-current={page === "device" ? "page" : undefined} onClick={()=>setPage("device")}><LabSymbol name="device"/><span>{tr("设备")}</span></button>
            <button aria-label={tr("设置")} title={tr("设置")} className={page === "settings" ? "active" : ""} aria-current={page === "settings" ? "page" : undefined} onClick={()=>{if(availableFirmwareUpdate(state))setSettingsTab('updates');setPage("settings");}}><LabSymbol name="settings"/><span>{tr("设置")}</span>{availableFirmwareUpdate(state)&&<i className="settings-update-dot" aria-label={language==='en'?'Keyboard firmware update available':'键盘固件有可用更新'}/>}</button>
          </nav>
        </div>
      </aside>
      <main>
        <header className="lab-page-header">
          <button type="button" className="sidebar-toggle" aria-expanded={!compactSidebar} aria-controls="lab-sidebar"
            aria-label={language==='en'?'Sidebar':'侧边栏'}
            title={compactSidebar?(language==='en'?'Expand sidebar':'展开侧边栏'):(language==='en'?'Collapse sidebar':'收起侧边栏')}
            onClick={()=>setCompactSidebar(value=>!value)}><PanelLeft size={18} strokeWidth={1.7}/></button>
          <h1>{pageTitle}</h1><div className="lab-page-tools"><VoiceControl page={page} unavailable={exiting||!!serviceError||!state} command={command} read={readState} membership={voiceMembership} open={voiceNavigate}/><button className="lab-connection lab-connection-v7" data-connection-state={connectionDisplay.stateId} onClick={()=>setPage("device")}><LabSymbol name="device" size={17}/><span>{connectionHeader(connectionDisplay,state?.device.keycaps?.region)}</span></button></div></header>
        {exiting && <div className="wireless-notice" role="status">{tr("正在完成当前操作…")}</div>}
        {!exiting && (window as Window & {__LAB_READ_ONLY_VOLUME__?:boolean}).__LAB_READ_ONLY_VOLUME__ &&
          <div className="startup-notice" role="status"><CircleAlert size={17}/><span>{language==='en'
            ? 'NuPhy Lab is running from a read-only volume. To update the app, quit, copy it to Applications in Finder and open it there.'
            : 'NuPhy Lab 正从只读位置运行。请退出软件，在访达中将它复制到「应用程序」，再从那里打开以更新软件。'}</span></div>}
        {!state&&!serviceError&&<div className="service-error" role="status">{tr('正在读取键盘与本机数据…')}</div>}
        {serviceError&&<div className="service-error service-error-v6" role="alert"><CircleAlert size={16}/><span>{tr('本地服务未响应：')}{tr(friendlyConnectionError(serviceError))}</span><Button kind="ghost" busy={checkingService} onClick={()=>{if(checkingService)return;setCheckingService(true);void refresh().finally(()=>setCheckingService(false));}}>{tr('重新检查')}</Button></div>}
        {state && !exiting && !serviceError && (state.device.connected || state.device.identified && state.device.firmwareDetectionAvailable) &&
          <KeyboardConnectionNotice key={state.device.connectionSessionId+':'+state.device.modelId} state={state} command={command} onDevice={page==="device"} openDevice={()=>setPage("device")}/>}
        <StartupGuide state={state} command={command} disabled={exiting}/>
        <AudioPendingNotice onReturn={()=>setPage('audio')}/>
        {draftStorageIssue?.model===modelId&&<div className="service-error" role="alert"><CircleAlert size={16}/><span>{tr(draftStorageIssue.kind==='read'?'暂时无法读取本机草稿。原记录已保留，请重试读取。':'草稿自动保存失败。当前内容仍在本窗口，关闭前请重试或保存到作品库。')}</span><Button kind="ghost" onClick={()=>draftStorageIssue.kind==='read'?retryDraftRead():writeLocalDraft(modelId,draft)}>{tr(draftStorageIssue.kind==='read'?'重试读取':'重试自动保存')}</Button><Button kind="ghost" onClick={openSave}>{tr('保存作品')}</Button></div>}
        <div className="page-content" inert={exiting}>
          {creative && <nav className="lab-tabs creative-tabs lab-segments" aria-label={tr("灯光创作")}><GlassLens value={activeTab}/>
            {tabs.map(([id,label])=><button key={id} data-voice-tab={id} aria-current={activeTab===id?'page':undefined} className={activeTab===id?'active':''} onClick={()=>selectStudioTab(id)}><ModeSymbol mode={id}/>{tr(label)}</button>)}
          </nav>}
          {creative && connectionDisplay.reason?.showWorkBody && <div className="wireless-notice">
            <p role="status">{connectionCopy(connectionDisplay.workBody)}</p>
            <button className="text-button" onClick={()=>setPage('device')}>{connectionCopy({zh:'查看设备',en:'View device'})}</button>
          </div>}
          {connectionDisplay.stateId === 'bluetoothOnly' && ['studio','library'].includes(page) && <div className="wireless-notice" role="status"><strong>{tr("蓝牙已连接 · 灯光需接线")}</strong><p>{tr("可以编辑、预览和保存作品；播放到键盘、按键灯效及灯光游戏需要 USB 有线连接。")}</p></div>}
          {nativeOnly && !showDesign && !showAirPaint && state && page === "studio" && <NativeLighting state={state} layout={layout} command={command}
            onOffline={() => setPage("offline")} onDevice={() => setPage("device")}/>}
          {page === "offline" && nativeOnly && <div className="wireless-notice" role="status"><p>{tr("离线绘图仅编辑和保存作品，不向当前固件发送逐键颜色。")}</p><Button onClick={() => setPage("studio")}>{tr("返回原生灯效")}</Button></div>}
          {showDesign && <AILighting value={lightingDesign} setValue={setLightingDesign} modelId={modelId} connected={!!state?.device.connected}
            available={!!state&&!serviceError&&!exiting&&addedFeatures.includes('studio')}
            playSession={canLibraryPlay&&connectionDisplay.stateId==='usbReady'?state?.device.connectionSessionId:undefined}
            command={command} play={(scene,session)=>sendLibraryScene(scene,undefined,session)}
            settings={()=>{setSettingsTab('ai');setPage('settings');}}
            library={()=>{setPage('library');setLibraryFilter('lighting');setLibrarySource('saved');}}/>}
          {showAirPaint && <AirPainting key={modelId} model={modelId} value={airDrawing} change={setAirDrawing}
            available={!!state&&!serviceError&&!exiting&&addedFeatures.includes('studio')}
            session={canLibraryPlay&&connectionDisplay.stateId==='usbReady'?state?.device.connectionSessionId:undefined}
            command={command} play={(scene,session)=>sendLibraryScene(scene,undefined,session)}
            library={()=>{setPage('library');setLibraryFilter('lighting');setLibrarySource('saved');}}/>}
          {tr(!showDesign && !showAirPaint && (page === "studio" && !nativeOnly || page === "offline" || page === "game") && (
            <Studio
              key={draftSession}
              mode={page === "game" ? "game" : page === "offline" || studioMode==='ai-lighting' || studioMode==='air-paint' ? "paint" : studioMode}
              layout={layout}
              state={state}
              connectionDisplay={connectionDisplay}
              command={command}
              draft={draft}
              editorId={editorOutput.current?.context===libraryPlayContext?editorOutput.current.id:undefined}
              initiallyPlaying={editorOutput.current?.scene===draft&&editorOutput.current.context===libraryPlayContext}
              setDraft={setStudioDraft}
              onSave={openSave}
              onBrowsePresets={() => {setLibraryFilter("lighting");setPage("library");}}
              onNavigateDevice={() => setPage("device")}
              onEditCodexColors={()=>{setFocusCodexColors(true);setPage("codex");}}
              notify={notify}
            />
          ))}{tr(" ")}
          {page === "audio" && <AudioPanel state={state} layout={layout} command={command}/>}
          {tr(page === "library" && (
            <UnifiedLibrary
              filter={libraryFilter} onFilter={setLibraryFilter} source={librarySource} onSource={setLibrarySource}
              lightingAdded={addedFeatures.includes('studio')} musicAdded={addedFeatures.includes('music')}
              onMusicEdit={editMusic} onBrowse={()=>{navigationEpoch.current++;}}
              layout={layout}
              state={state}
              display={connectionDisplay}
              serviceError={serviceError}
              transitionBusy={libraryPlayBusy || saveBusy || featureBusy || exiting}
              command={command}
              onLoad={scene=>{void loadFromLibrary(scene);}}
              onPlay={scene=>{void playLibraryScene(scene);}}
              onNew={() => {void loadFromLibrary({
                  name: "未命名作品",
                  colors: blankColors(),
                  animation: { ...DEFAULT_ANIMATION },
                },true);}}
              notify={notify}
            />
          ))}{tr(" ")}
          {tr(page === "codex" && (agentSource(state) === "claude"
            ? <ClaudeCode state={state} command={command} notify={notify} focusColors={focusCodexColors} readState={readState} serviceError={serviceError} />
            : <Codex state={state} command={command} focusColors={focusCodexColors} readState={readState} serviceError={serviceError} />))}{tr(" ")}
          {tr(page === "device" && (
            <Device
              state={state}
              command={command}
              serviceError={serviceError}
              display={connectionDisplay}
              onRefresh={refresh}
              layout={layout}
              onOffline={()=>setPage(nativeOnly ? "offline" : "studio")}
            />
          ))}
          {page === "features" && <FeatureCenter added={addedFeatures} busy={featureBusy||!state||!!serviceError||exiting} onToggle={id=>void toggleFeature(id)} onOpen={id=>{if(id==='music')setMusicEntry(null);setPage(id);}}/>}
          {page === "music" && <MusicLab entry={musicEntry} onLibrary={browseMusic}/>}
          {page === "typing-sounds" && <TypingSounds/>}
          {page === 'drag-convert' && <DragConvertLab/>}
          {page === "selection-question" && <SmartSelectionPage/>}
          {page === "dock-scenes" && <DockScenes/>}
          {(page === "screen-awareness" || page === "smart-clipboard") && <AssistSettings key={page} feature={page} onPermissions={()=>{setSettingsTab("permissions");setPage("settings");}} onModels={()=>{setSettingsTab("ai");setPage("settings");}}/>}
          {page === "egg-one" && addedFeatures.includes("egg-one") && <EggOne/>}
          {page === "phone-trackpad" && <PhoneTrackpad/>}
          {page === "control-deck" && <ControlDeckSettings entry={deckEntry} onModels={()=>{setSettingsTab("ai");setPage("settings");}}/>}
          {page==="device" && addedFeatures.includes("control-deck") && <button className="deck-device-entry" onClick={()=>{setDeckEntry(previous=>({kind:"binding",serial:previous.serial+1}));setPage("control-deck");}}>{language==="en"?"Bind a keyboard or mouse control":"为键盘或鼠标绑定控制台功能"}</button>}
          {page === "key-buddy" && <KeyBuddySettings onModels={()=>{setSettingsTab("ai");setPage("settings");}}/>}
          {page === "desktop-shelf" && <DesktopToolsSettings/>}
          {page === "screen-replay" && <ScreenReplay onPermissions={()=>{setSettingsTab("permissions");setPage("settings");}}/>}
          {page === "color-picker" && <ColorPicker onPermissions={()=>{setSettingsTab("permissions");setPage("settings");}}/>}
          {page === "voice-input" && <VoiceInput/>}
          {page === "keyboard-pocket" && <KeyboardPocketLab/>}
          {page === "settings" && <Settings state={state} command={command} display={connectionDisplay} onNavigateStudio={()=>setPage("studio")} initialTab={settingsTab}/>}
        </div>
      </main>
      {toast&&<FeedbackToast key={toast.id} message={toast.message} kind={toast.kind} onClose={()=>setToast(null)}/>}
      {pendingLibraryPlay&&<Modal title={tr('当前草稿有未保存修改')} width={560} busy={saveBusy||draftTransitionBusy} initialFocus="cancel" onClose={()=>{if(!saveLock.current&&!transitionLock.current){finishLibraryPlay(pendingLibraryPlay.id);setSaveError('');}}} className="library-play-guard-v8" footer={<>
        <Button kind="ghost" data-modal-cancel disabled={saveBusy||draftTransitionBusy} onClick={()=>{finishLibraryPlay(pendingLibraryPlay.id);setSaveError('');}}>{tr('取消')}</Button>
        <Button busy={draftTransitionBusy} disabled={saveBusy} onClick={()=>run(adoptLibraryPlay(pendingLibraryPlay))}>{tr(pendingLibraryPlay.action==='new'?'放弃修改并新建':'放弃修改并打开')}</Button>
        <Button kind="primary" data-modal-retry busy={saveBusy||draftTransitionBusy} disabled={!pendingLibraryPlay.saved&&!(draft.name.trim()||guardSaveName.trim())} onClick={()=>run(saveThenLibraryPlay())}>{tr(saveBusy?'保存中…':pendingLibraryPlay.saved?(pendingLibraryPlay.action==='new'?'重试新建':'重试打开'):pendingLibraryPlay.action==='new'?(saveError?'重试保存后新建':'保存后新建'):(saveError?'重试保存后打开':'保存后打开'))}</Button>
      </>}>
        <p>{tr('先处理「')}<span translate="no">{displayPresetName(draft.name,tr)||tr('未命名作品')}</span>{pendingLibraryPlay.action==='new'?tr('」的修改，再新建作品。'):<>{tr('」的修改，再打开「')}<span translate="no">{displayPresetName(pendingLibraryPlay.scene.name,tr)}</span>{language==='en'?'”.':'」。'}</>}</p>
        {!draft.name.trim()&&<label className="form-field">{tr('作品名称')}<input aria-label={tr('保存当前草稿名称')} value={guardSaveName} disabled={saveBusy} maxLength={80} onChange={event=>{setGuardSaveName(event.target.value);setSaveError('');}}/></label>}
        <p className="muted">{tr('取消会保留当前草稿和键盘输出。')}</p>
        {saveError&&<div className="overlay-error" role="alert"><CircleAlert size={14}/><span>{tr(saveError)}</span></div>}
      </Modal>}
      {saveOpen&&<Modal title={tr('保存作品')} busy={saveBusy} initialFocus="input" onClose={()=>setSaveOpen(false)} footer={<><Button kind="ghost" disabled={saveBusy} onClick={()=>setSaveOpen(false)}>{tr('取消')}</Button><Button kind="primary" busy={saveBusy} disabled={!saveName.trim()} onClick={()=>run(save())}>{tr(saveBusy?'保存中…':saveError?'重试保存':'保存作品')}</Button></>}>
        <label className="form-field">{tr('作品名称')}<input aria-label={tr('保存作品名称')} aria-invalid={!saveName.trim()&&Boolean(saveError)} value={saveName} disabled={saveBusy} maxLength={80} onChange={event=>{setSaveName(event.target.value);setSaveError('');}} onKeyDown={event=>{if(event.key==='Enter'&&!event.nativeEvent.isComposing){event.preventDefault();run(save());}}}/></label>
        {!saveName.trim()&&<p className="overlay-field-error">{tr('请输入作品名称。')}</p>}
        {draft.id&&<label className="checkbox-field"><input type="checkbox" checked={saveCopy} disabled={saveBusy} onChange={event=>setSaveCopy(event.target.checked)}/>{tr('另存为新作品')}</label>}
        <p className="muted">{tr('图案、颜色、动画与触发规则一起保存。')}</p><p className="muted">{tr('输出亮度是全局设置，不随作品保存。')}</p><p className="muted">{tr('保存到')}{' '}{getKeyboardProfile(modelId).name} · {tr('我的作品')}</p>
        {saveError&&saveName.trim()&&<div className="overlay-error" role="alert"><CircleAlert size={14}/><span>{tr(saveError)}</span></div>}
      </Modal>}
    </div>
    </KeyboardModuleContext.Provider>
  );
}
