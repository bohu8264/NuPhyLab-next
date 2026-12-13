import { GlassLens } from "./third-party/liquid-glass/glass-lens";
import {useState} from 'react';
import {Plus, Minus} from 'lucide-react';
import {DEFAULT_EFFECT_PALETTE} from '../../shared/effect-palette.mjs';
import {AUDIO_EFFECTS} from '../../shared/audio-effects.mjs';
import {isTypingTrigger} from '../../shared/trigger.mjs';
import {useLanguage} from './i18n';
import type {Scene, EffectColors} from './types';
import './effect-colors.css';

export function colorsForScene(scene: Scene): EffectColors {
  return scene.audio ?? (isTypingTrigger(scene.trigger) ? scene.trigger! : scene.animation);
}

// The edge of a radial or moving effect can be nearly black. Start a new
// single-color rendition from its brightest lit key, before artwork dimming.
export function initialEffectColor(scene:Scene):string {
  const color=colorsForScene(scene).color??scene.animation.colorOverride;
  if(color)return color;
  let brightest='#ffffff', peak=0;
  for(const value of scene.colors){
    const rgb=parseInt(value.slice(1),16);
    const level=Math.max(rgb>>16,(rgb>>8)&255,rgb&255);
    if(level>peak){peak=level;brightest=value;}
  }
  return brightest;
}

export function originalEffectColors(scene:Scene):EffectColors {
  if (scene.audio) {
    const original=AUDIO_EFFECTS.find(effect=>effect.id===scene.audio!.effect);
    return {color:original?.color??'#68caff',colorMode:original?.colorMode??'colorful',palette:undefined};
  }
  const cross=scene.trigger?.effect==='cross';
  return {colorMode:undefined,palette:undefined,color:cross?(scene.trigger?.colorMode? '#ffffff':scene.trigger?.color??'#ffffff'):undefined};
}

export function sceneWithColors<T extends Scene>(scene:T, colors:EffectColors):T {
  if (scene.audio) return {...scene, audio:{...scene.audio,...colors}};
  if (isTypingTrigger(scene.trigger)) return {...scene, trigger:{...scene.trigger!,...colors}};
  return {...scene, animation:{...scene.animation,...colors}};
}

export function EffectColorEditor({value, fallbackColor, onChange, onRestore, restoreEnabled, separateWheel=false, initialPalette}:{
  value:EffectColors; fallbackColor:string; onChange:(patch:EffectColors)=>void;
  onRestore?:()=>void; restoreEnabled?:boolean; separateWheel?:boolean; initialPalette:()=>readonly string[];
}) {
  const en=useLanguage()==='en';
  const palette=value.palette ?? (value.colorMode==='colorful'?initialPalette():DEFAULT_EFFECT_PALETTE);
  const single=value.color ?? fallbackColor;
  const mode=value.colorMode;
  const choose=(colorMode:'single'|'colorful')=>onChange(colorMode==='single'
    ? {colorMode,color:single} : {colorMode,palette:[...(value.palette??initialPalette())]});
  const label=en?'Color mode':'配色模式';
  return <div className="effect-colors">
    <div className="effect-color-modes lab-segments" role="group" aria-label={label}><GlassLens value={mode ?? null}/>
      <button type="button" aria-pressed={mode==='single'} onClick={()=>choose('single')}>{en?'Single color':'单色'}</button>
      <button type="button" aria-pressed={mode==='colorful'} onClick={()=>choose('colorful')}>{en?'Multicolor':'彩色'}</button>
    </div>
    {(!mode||mode==='colorful'&&!value.palette)&&<span className="effect-color-original">{en?'Original colors':'原配色'}</span>}
    {mode==='single'&&!separateWheel&&<ColorStop label={en?'Effect color':'灯效颜色'} color={single} onChange={color=>onChange({colorMode:'single',color})}/>}
    {mode==='colorful'&&<div className="effect-color-stops">
      {palette.map((color,index)=><ColorStop key={index} label={(en?'Color ':'颜色 ')+(index+1)} color={color}
        onChange={next=>onChange({colorMode:'colorful',palette:palette.map((value,i)=>i===index?next:value)})}/>)}
      <div className="effect-color-count">
        <button type="button" title={en?'Add color':'添加颜色'} aria-label={en?'Add color':'添加颜色'} disabled={palette.length>=8} onClick={()=>onChange({palette:[...palette,DEFAULT_EFFECT_PALETTE[palette.length%DEFAULT_EFFECT_PALETTE.length]]})}><Plus size={14}/></button>
        <button type="button" title={en?'Remove last color':'移除末尾颜色'} aria-label={en?'Remove last color':'移除末尾颜色'} disabled={palette.length<=2} onClick={()=>onChange({palette:palette.slice(0,-1)})}><Minus size={14}/></button>
      </div>
    </div>}
    {onRestore&&<button type="button" className="effect-color-reset" disabled={!restoreEnabled} onClick={onRestore}>{en?'Restore original colors':'还原配色'}</button>}
  </div>;
}

function ColorStop({label,color,onChange}:{label:string;color:string;onChange:(color:string)=>void}) {
  const [typing,setTyping]=useState<string|null>(null);
  function enterHex(text:string) {
    setTyping(text);
    if (/^#?[a-f0-9]{6}$/i.test(text)) onChange(('#'+text.replace(/^#/,'')).toLowerCase());
  }
  return <span className="effect-color-stop"><input type="color" aria-label={label} value={color}
    onChange={event=>{setTyping(null);onChange(event.target.value.toLowerCase());}}/>
    <input type="text" aria-label={label+' HEX'} value={typing??color.toUpperCase()} maxLength={7} spellCheck={false}
      onChange={event=>enterHex(event.target.value)} onBlur={()=>setTyping(null)}
      onKeyDown={event=>{if(event.key==='Enter'){event.preventDefault();event.currentTarget.blur();}}}/>
  </span>;
}
