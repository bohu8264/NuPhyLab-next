export type AirPaintMotion = {brush:'comet'|'ripple';color:string;points:number[];resampled?:true};
export type AirPaintRange = [number,number];
export function validAirPaintMotion(value:unknown):value is AirPaintMotion;
export function validAirPaintRange(value:unknown):value is AirPaintRange;
