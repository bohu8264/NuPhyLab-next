import {hexToHsv,hsvToHex} from '../../shared/color.mjs';
import {DEFAULT_EFFECT_PALETTE} from '../../shared/effect-palette.mjs';
import {createAudioPreview} from '../../shared/audio-preview.mjs';
import {isTypingTrigger} from '../../shared/trigger.mjs';
import {artworkSourceColors} from '../../shared/effect-source-colors.mjs';
import {KEY_EFFECT_PRESETS} from '../../shared/key-effects.mjs';
import {PRISM_CHASE} from '../../shared/prism-chase.mjs';
import {AURORA_BLOOM_PALETTE} from '../../shared/aurora-bloom.mjs';
import type {AudioEffect} from '../../shared/audio-effects.mjs';
import type {Key,Scene} from './types';

const liveCache=new WeakMap<Key[],Map<string,readonly string[]>>();

function companion(color:string) {
  const {h,s,v}=hexToHsv(color);
  return hsvToHex({h:s<.12?210:(h+180)%360,s:s<.12?.56:s,v:Math.max(.78,v)}).toLowerCase();
}

function editablePalette(colors:readonly string[]) {
  if(!colors.length)return DEFAULT_EFFECT_PALETTE;
  return colors.length===1?[colors[0],companion(colors[0])]:colors;
}

function cachedLive(layout:Key[],key:string,render:()=>readonly string[]) {
  let entries=liveCache.get(layout);
  if(!entries){entries=new Map();liveCache.set(layout,entries);}
  if(!entries.has(key))entries.set(key,render());
  return entries.get(key)!;
}

export function audioOriginalPalette(effect:AudioEffect,layout:Key[]) {
  return cachedLive(layout,'audio-'+effect,()=>{
    const preview=createAudioPreview(layout,{effect,colorMode:'colorful',color:'#ffffff'});
    const frames=[200,600,1100,1750].map(ms=>({colors:preview.render(ms)}));
    // Native audio colors use full value and a separate volume envelope.
    // Recover each sample's hue before the live renderer applies volume again.
    const hues=artworkSourceColors(frames[0].colors,frames).map(color=>
      hsvToHex({h:hexToHsv(color).h,s:.9,v:1}).toLowerCase());
    return editablePalette(hues);
  });
}

export function originalScenePalette(scene:Scene,layout:Key[]=[]):readonly string[] {
  if(scene.audio)return audioOriginalPalette(scene.audio.effect,layout);
  if(isTypingTrigger(scene.trigger)){
    const effect=scene.trigger!.effect;
    if(effect==='cross'){
      const color=scene.trigger!.color??scene.animation.colorOverride??'#ffffff';
      return [color,companion(color)];
    }
    if(effect===PRISM_CHASE.id)return PRISM_CHASE.palette;
    return effect==='aurora-bloom'?AURORA_BLOOM_PALETTE
      :KEY_EFFECT_PRESETS.find(preset=>preset.id===effect)?.palette??DEFAULT_EFFECT_PALETTE;
  }
  const frames=scene.animation.effect==='frames'&&scene.animation.frames?.length?scene.animation.frames:undefined;
  return editablePalette(artworkSourceColors(scene.colors,frames));
}
