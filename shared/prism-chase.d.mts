import type {PresetKey} from './presets.mjs';
import type {TriggerConfig, TypingEffect} from './trigger.mjs';
export const PRISM_CHASE: Readonly<{id:'prism-chase'; name:string; englishName:string; description:string; englishDescription:string; palette:readonly string[]}>;
export class PrismChase implements TypingEffect {
  constructor(keys:readonly PresetKey[], random?:()=>number);
  readonly activeWaves:number;
  readonly suggestedKey:string|undefined;
  clear():void;
  fire(code:string, now:number):boolean;
  render(now:number, config?:Partial<TriggerConfig>):string[];
}
export function prismChaseThumbnail(keys:readonly PresetKey[], config?:Partial<TriggerConfig>):string[];
