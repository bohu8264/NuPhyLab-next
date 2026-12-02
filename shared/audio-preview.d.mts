import type {PresetKey} from './presets.mjs';
import type {AudioVisual} from './audio-effects.mjs';
export function audioThumbnail(keys:readonly PresetKey[], visual:AudioVisual):string[];
export function createAudioPreview(keys:readonly PresetKey[], visual:AudioVisual):{render(elapsedMs:number):string[]};
