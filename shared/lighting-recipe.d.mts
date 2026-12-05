import type {KeyboardModel} from './layout.mjs';
type LightingDirection = 'right'|'left'|'up'|'down';
interface LegacyLightingRecipe {
  version:1; palette:string[]; pattern:'solid'|'gradient'|'bands'|'radial';
  motion:'still'|'breathe'|'flow'|'twinkle'; direction:LightingDirection;
  speed:number; brightness:number; accents:{keys:string[];color:string}[];
}
interface LightingProgram {
  version:2;
  brightness:number;
  loop:boolean;
  steps:{duration:number;layers:{
    palette:string[];region:'all'|'left'|'right'|'center'|'top'|'bottom'|'topRow'|'bottomRow';
    pattern:'solid'|'gradient'|'bands'|'radial'; direction:LightingDirection;
    motion:'still'|'breathe'|'scroll'|'twinkle'|'blink'|'chase'|'move'; cycles:number;
    pixels?:string[]; keys?:string[];
  }[]}[];
}
export type LightingRecipe = LegacyLightingRecipe | LightingProgram;
export type LightingDesignIssue = 'keys'|'color'|'gradient'|'shape'|'movement'|'breathing'|'flashing';
export function normalizeLightingRecipe(value:unknown):LightingRecipe;
export function parseLightingDesign(text:unknown,options?:{upgradeLegacy?:boolean}):{name:string;recipe:LightingRecipe};
export function describeLightingLayout(modelId:KeyboardModel):{
  model:KeyboardModel;pixelColumns:number;pixelRows:number;rows:[string,number][][];keycapLegends?:Record<string,string>;
};
export function checkLightingDescription(recipe:LightingRecipe,prompt:string,modelId:KeyboardModel):{
  recipe:LightingRecipe;issue?:LightingDesignIssue;
};
export function renderLightingRecipe(recipe:LightingRecipe,modelId:KeyboardModel):{
  colors:string[];animation:{effect:'static'|'pulse'|'frames';direction:LightingDirection;speed:number;loop:boolean;frames:{colors:string[];duration:number}[];brightness:number};
};
