export type PresetKey = {
  index: number;
  code: string;
  x: number;
  y: number;
  w: number;
  h?: number;
};
export type PresetAnimation = {
  effect: "static" | "move" | "pulse" | "wave" | "frames";
  direction: "left" | "right" | "up" | "down";
  speed: number;
  loop: boolean;
  brightness?: number;
  frames: { colors: string[]; duration: number }[];
};
export type Preset = {
  id: string;
  name: string;
  category: "pattern" | "motion";
  description: string;
  colors: string[];
  animation: PresetAnimation;
  audio?: import('./audio-effects.mjs').AudioVisual;
  trigger?: import('./trigger.mjs').TriggerConfig;
};
export type LightingPresetKind = 'trigger' | 'audio' | 'normal';
export function lightingPresetKind(scene:{audio?:unknown;trigger?:unknown}):LightingPresetKind;
export const DEFAULT_COLOR: string;
export function heartColors(keys: readonly PresetKey[], color?: string): string[];
export function createPresets(keys: readonly PresetKey[]): Preset[];
