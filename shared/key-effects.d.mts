import type {PresetKey} from './presets.mjs';
import type {TriggerConfig, TypingEffect} from './trigger.mjs';
export type DesignedKeyEffectId = 'echo-rings' | 'rail-runner' | 'ember-fountain' | 'prism-fan' | 'ice-fracture' | 'orbit-trail' | 'fireflies' | 'silk-ribbon' | 'prism-relay';
export const KEY_EFFECT_PRESETS: readonly Readonly<{id:DesignedKeyEffectId; name:string; englishName:string; description:string; englishDescription:string;palette:readonly string[]}>[];
export function isDesignedKeyEffect(id:unknown):id is DesignedKeyEffectId;
export function createDesignedKeyEffect(keys:readonly PresetKey[], id:string):TypingEffect|null;
export function designedKeyThumbnail(keys:readonly PresetKey[], config:Partial<TriggerConfig> & {effect:DesignedKeyEffectId}):string[];
