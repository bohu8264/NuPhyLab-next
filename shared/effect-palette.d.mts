export type EffectAppearance = {
  colorMode?: 'single'|'colorful';
  color?: string;
  palette?: readonly string[];
};
export const DEFAULT_EFFECT_PALETTE:readonly string[];
export function validateEffectPalette(value:unknown):string[];
export function sampleEffectPalette(palette:readonly string[],position:number):string;
export function recolorEffectFrame(colors:readonly string[],config?:EffectAppearance,
  layout?:readonly {index:number;x:number;y:number;w:number;h?:number}[],sourceColors?:readonly string[]):string[];
export function effectPointColor(config:EffectAppearance):((rgb:number[],position:number)=>number[])|null;
