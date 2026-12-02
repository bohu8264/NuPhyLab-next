import type {DesignedKeyEffectId} from './key-effects.mjs';
import type {PresetKey} from './presets.mjs';
export type TriggerConfig = { code: string; count: number; intervalMs: number; effect?: 'cross' | 'aurora-bloom' | DesignedKeyEffectId; color?: string; speed?: number; brightness?: number };
export type TriggerKey = { code: string; label: string; keyCode: number };
export const DEFAULT_TRIGGER: Readonly<TriggerConfig>;
export const TRIGGER_KEYS: readonly Readonly<TriggerKey>[];
export const TYPING_KEYS: readonly Readonly<TriggerKey>[];
export function isTypingTrigger(config?: {effect?: string} | null): boolean;
export function typingKeysForTrigger(config?: {effect?: string} | null): readonly Readonly<TriggerKey>[];
export function resolveTypingKeyCode(code: string, layout: readonly {code: string}[]): string | null;
export function validateTrigger(input?: unknown): TriggerConfig;
export function triggerPlaybackConfig(input?: unknown, animation?: {brightness?:number;colorOverride?:string;hueShift?:number}): TriggerConfig;

export const keyLightInputs:typeof TYPING_KEYS;

export interface TypingEffect {
  fire(code:string, now:number):boolean;
  render(now:number, config?:Pick<TriggerConfig, 'speed'|'brightness'|'color'>):string[];
  clear():void;
  readonly activeWaves:number;
}
export function typingEffectDescription(effect?:string):string|undefined;
export function createTypingEffect(layout:readonly PresetKey[], effect?:string):TypingEffect|null;
export function typingEffectThumbnail(layout:readonly PresetKey[], config?:Partial<TriggerConfig>|null):string[];
