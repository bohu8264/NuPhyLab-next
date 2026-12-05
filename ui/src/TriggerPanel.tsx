import {originalScenePalette} from './originalEffectPalette';
import { rangeStyle } from "./rangeStyle";
import { t as tr } from "./i18n";
import { useEffect, useLayoutEffect, useRef, useState, type RefObject } from "react";
import { ArrowUpRight, Play } from "lucide-react";
import { DEFAULT_TRIGGER, isTypingTrigger, triggerPlaybackConfig, typingEffectHasLight, createTypingEffect, typingEffectDescription } from "../../shared/trigger.mjs";
import {ColorWheel} from "./ColorWheel";
import type {HSV} from "../../shared/color.mjs";
import {EffectColorEditor, colorsForScene, initialEffectColor, sceneWithColors, originalEffectColors} from "./EffectColors";
import { applyArtworkAppearance } from "../../shared/render-animation.mjs";
import { isFunctionLightKey, watchLightingKeys } from "./lightingKeyEvents";
import { TriggerKeyRecorder } from "./TriggerKeyRecorder";
import { Button, run } from "./primitives";
import type { AppState, Command, Key, Notify, Scene, TriggerConfig } from "./types";
import './inline-overlays-v6.css';

export function useTriggerKeys(state: AppState | null, command: Command, layout: Key[]) {
  const latest = useRef(command);
  latest.current = command;
  const config = state?.trigger?.config;
  const typing = isTypingTrigger(config);
  const single = typing ? undefined : config?.code;
  const active = state?.playback.mode === 'trigger' && state.trigger?.armed && state.trigger.monitor === 'window';
  useEffect(() => {
    if (!active) return;
    return watchLightingKeys(layout, (code, press) => {
      if (!typing) {
        if (code !== single || press.modified) return;
        if (press.target instanceof HTMLElement && (press.target.isContentEditable || press.target.closest(
          "input,textarea,select,button,a,[role='slider'],[role='textbox'],[role='dialog'],[contenteditable='true']",
        ))) return;
      }
      run(latest.current({op:'triggerKey', code}));
    }, typing || isFunctionLightKey(single) || (single === 'Backquote' && layout.some(key => key.code === 'IntlBackslash')), single);
  }, [active, typing, single, layout]);
}

export function TriggerPanel({
  state, command, draft, setDraft, layout, notify, onColors, onPreviewColors,
  previewFire, onTryTypingKey, ownsTypingOutput, previewOnKeyboard=ownsTypingOutput, editorId,
}: {
  state: AppState | null;
  command: Command;
  draft: Scene;
  setDraft: (scene: Scene) => void;
  layout: Key[];
  notify: Notify;
  onColors: (colors: string[], history?: boolean) => void;
  onPreviewColors?: (colors:string[]|null) => void;
  previewFire: RefObject<((code?:string)=>void)|null>;
  onTryTypingKey: (code?:string)=>void;
  ownsTypingOutput: boolean;
  previewOnKeyboard?: boolean;
  editorId: string;
}) {
  const config = draft.trigger || DEFAULT_TRIGGER;
  const typing = isTypingTrigger(config);
  const cross = config.effect === 'cross';
  const speedLabel = cross || config.effect === 'aurora-bloom' ? '扩散速度' : '动画速度';
  const effective = triggerPlaybackConfig(config, draft.animation);
  const draftRef = useRef(draft);
  draftRef.current = draft;
  const colorMemory=useRef<HSV|null>(null);
  const originalColors=useRef(originalEffectColors(draft));
  const mounted = useRef(true);
  useEffect(() => { mounted.current = true; return () => { mounted.current = false; }; }, []);
  const trigger = state?.trigger;
  const armed = Boolean(trigger?.armed && state?.playback.mode === "trigger");
  const [busy, setBusy] = useState(false),[error,setError]=useState('');
  const [previewFocused, setPreviewFocused] = useState(false);
  const previewInput = useRef<HTMLTextAreaElement>(null);
  const pending=useRef(false);
  const setConfig = (patch: Partial<TriggerConfig>) => {
    const current=draftRef.current,animation={...current.animation};
    if(patch.color!==undefined)delete animation.colorOverride;
    const next={...current,animation,trigger:{...(current.trigger||DEFAULT_TRIGGER),...patch}};
    draftRef.current=next;setDraft(next);
  };
  useLayoutEffect(()=>{
    if(!typing||previewOnKeyboard){previewFire.current=null;onPreviewColors?.(null);return;}
    const engine = createTypingEffect(layout, config.effect);
    if (!engine) return;
    let frame:number|null=null,stopped=false;
    const update=(now:number)=>{
      if(stopped)return;
      frame=null;onPreviewColors?.(engine.render(now,effective));
      if(engine.activeWaves)frame=window.requestAnimationFrame(update);
    };
    if(config.effect==='prism-chase')update(window.performance.now());
    previewFire.current=code=>{
      if(!engine.fire(code ?? engine.suggestedKey ?? 'Space',window.performance.now()))return;
      if(frame===null)frame=window.requestAnimationFrame(update);
    };
    return()=>{stopped=true;previewFire.current=null;if(frame!==null)window.cancelAnimationFrame(frame);engine.clear();onPreviewColors?.(null);};
  },[typing,config.effect,previewOnKeyboard,layout,effective.color,effective.speed,effective.brightness,effective.colorMode,effective.palette?.join(""),onPreviewColors,previewFire]);
  useEffect(() => {
    if (!typing || previewOnKeyboard || !previewFocused) return;
    return watchLightingKeys(layout, (code, press) => {
      if (press.target === previewInput.current) previewFire.current?.(code);
    }, true);
  }, [typing, previewOnKeyboard, layout, previewFocused, previewFire]);
  const perform = async (body: Record<string, unknown>) => {
    if(pending.current)return;
    pending.current=true;setBusy(true);setError('');
    try { await command(body,{silent:true}); }
    catch(error){setError(error instanceof Error?error.message:'操作未完成，请重试。');throw error;}
    finally { pending.current=false;setBusy(false); }
  };
  const hasPattern = typing ? typingEffectHasLight(effective)
    :applyArtworkAppearance(draft.colors,draft.animation,layout).some(value=>value.toLowerCase()!=='#000000');
  const arm = async () => {
    if(!hasPattern){notify((draft.animation.brightness??100)===0?'作品亮度为 0%，调高亮度后可启用按键触发。':'当前设置下图案没有亮起的按键，请调整颜色或作品亮度。');return;}
    const settings=triggerPlaybackConfig(config,draft.animation),colors=applyArtworkAppearance(draft.colors,draft.animation,layout);
    await perform({op:'triggerArm',colors,trigger:settings,...(typing&&{editorId,connectionSessionId:state?.device.connectionSessionId})});
    if(mounted.current)setDraft({...draftRef.current,trigger:draftRef.current.trigger||config});
  };
  const signature=(value:unknown)=>JSON.stringify(Object.entries((value??{}) as Record<string,unknown>).sort(([a],[b])=>a.localeCompare(b)));
  const changed=typing&&armed&&signature(effective)!==signature(trigger?.config);
  const testOnce=()=>{
    if(typing){onTryTypingKey(config.effect === 'prism-chase' ? undefined : 'Space');return;}
    return perform({op:'triggerFire'});
  };
  return <aside className="v5-properties v5-trigger-properties">
    <h3>{tr("触发规则")}</h3>
    {typing?<>
      <p>{tr(typingEffectDescription(config.effect) ?? '')}</p>
      <label className="v5-property-field v5-trigger-speed"><span>{tr(speedLabel)}<span>{config.speed??4}</span></span>
        <input aria-label={tr(speedLabel)} type="range" min="1" max="10" step="1" value={config.speed??4} style={rangeStyle(config.speed??4,1,10)}
          onChange={event=>{const speed=Number(event.target.value);if(Number.isFinite(speed)&&speed>=1&&speed<=10)setConfig({speed});}}/>
      </label>
      {config.effect !== 'prism-chase' && <p className="muted">{tr('连续按键独立叠加')}</p>}
      <label className="v5-trigger-preview"><textarea rows={3} style={{width:'100%',resize:'vertical'}} aria-label={tr('在此输入以预览灯效')} placeholder={tr('在此输入以预览灯效')}
        ref={previewInput} onFocus={()=>setPreviewFocused(true)} onBlur={()=>setPreviewFocused(false)}/></label>
      <p className="muted">{tr('预览输入仅用于触发灯效，不会保存文字。')}</p>
    </>:<>
      <section className="v5-trigger-key"><TriggerKeyRecorder value={config.code} onChange={code=>setConfig({code})}/></section>
      <label className="v5-trigger-count"><span>{tr('闪烁次数')}</span><input aria-label={tr('闪烁次数')} type="number" min="1" max="20" value={config.count}
        onChange={event=>{const value=Number(event.target.value);if(Number.isInteger(value)&&value>=1&&value<=20)setConfig({count:value});}}/></label>
      <label className="v5-property-field v5-trigger-speed"><span>{tr('闪烁速度')}<span>{tr(`${(config.intervalMs/1000).toFixed(1)} 秒`)}</span></span>
        <input aria-label={tr('闪烁速度')} type="range" min="200" max="2000" step="100" value={2200-config.intervalMs} style={rangeStyle(2200-config.intervalMs,200,2000)} onChange={event=>setConfig({intervalMs:2200-Number(event.target.value)})}/>
      </label>
    </>}
    <section className="v5-trigger-color"><h3>{tr('触发颜色')}</h3>
      <EffectColorEditor initialPalette={()=>originalScenePalette(draft,layout)} value={colorsForScene(draft)} fallbackColor={initialEffectColor(draft)}
        separateWheel={cross} onChange={patch=>setDraft(sceneWithColors(draftRef.current,patch))}
        onRestore={()=>setDraft(sceneWithColors(draftRef.current,originalColors.current))} restoreEnabled={Boolean(colorsForScene(draft).colorMode)}/>
      {cross&&config.colorMode!=='colorful'&&<ColorWheel color={config.color??'#ffffff'} memory={colorMemory}
        onChange={color=>config.colorMode==='single'?setDraft(sceneWithColors(draftRef.current,{color:color.toLowerCase()})):setConfig({color:color.toLowerCase()})}/>}
    </section>
    <div className="v5-trigger-listening"><span><i className="status-dot"/>{tr(armed?trigger?.monitor==='global'?'全局监听':'窗口内监听':'启用后开始监听')}</span>
      <p>{tr(typing?'启用后在其他应用打字也会触发，按键照常输入。':armed&&trigger?.monitor!=='global'?'点击图案后按键。':'按键仍会正常输入。')}</p>
    </div>
    {changed&&<p className="inline-v6-notice">{tr('颜色和速度已修改，点击应用设置更新键盘。')}</p>}
    <div className="v5-trigger-test">
      {armed&&<Button busy={busy} disabled={!hasPattern || (typing&&!ownsTypingOutput)} onClick={()=>run(arm())}>{tr('应用设置')}</Button>}
      <Button kind="ghost" busy={busy} icon={<Play size={16}/>} disabled={typing?!hasPattern:!armed||trigger?.flashing} onClick={()=>{const result=testOnce();if(result)run(result);}}>{tr(typing?'试放一次':'试闪一次')}</Button>
      {!typing&&!armed&&<span>{tr('启用后可试闪')}</span>}
    </div>
    {trigger?.warning&&<details className="trigger-warning inline-v6-details"><summary>{tr('全局监听提示')}</summary><div className="inline-v6-detail-body"><p>{tr(trigger.warning)}</p><p>{tr('按键仍会正常输入。')}</p>{armed&&trigger.monitor==='window'&&<p>{tr('点击图案后按键。')}</p>}<Button kind="ghost" icon={<ArrowUpRight size={14}/>} onClick={()=>window.dispatchEvent(new CustomEvent('nuphylab:navigate',{detail:'permissions'}))}>{tr('管理权限')}</Button></div></details>}
    {error&&<div className="inline-v6-notice inline-v6-error" role="alert">{tr(error)}</div>}
    {!hasPattern&&<p className="trigger-warning">{tr((draft.animation.brightness??100)===0?'作品亮度为 0%，调高亮度后可启用按键触发。':typing?'当前设置下图案没有亮起的按键，请调整颜色或作品亮度。':'当前没有亮起的按键，先选一个图案。')}</p>}
  </aside>;
}
