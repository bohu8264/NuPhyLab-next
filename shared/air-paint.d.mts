import type {AirPaintMotion, AirPaintRange} from './air-paint-motion.mjs';
import type {KeyboardKey, KeyboardModel} from './layout.mjs';

export type AirBrush = 'comet'|'ripple';
export type AirPoint = {x:number;y:number;t:number;lift:boolean};
export type AirCanvas = {width:number;height:number;keys:KeyboardKey[];off:string[]};
export class AirPaintTrace {
  recent:AirPoint[]; duration:number; first:AirPoint|null;
  add(sample:AirPoint):void;
}
export const AIR_PAINT_FRAME_MS: number;
export function airPaintCanvas(modelId:KeyboardModel):AirCanvas;
export function airPaintFrame(canvas:AirCanvas,samples:AirPoint[],time:number,color:string,brush:AirBrush):string[];
export function airPaintAnimation(canvas:AirCanvas,samples:AirPoint[]|AirPaintTrace,duration:number,color:string,brush:AirBrush):{
  colors:string[];animation:{effect:'frames';loop:true;direction:'right';speed:4;timing:'recorded';airPaint:AirPaintMotion;frames:{colors:string[];duration:number;airPaintRange:AirPaintRange}[]}
}|null;
