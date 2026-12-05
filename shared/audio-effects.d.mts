export type AudioEffect = 'pulse'|'spectrum'|'ripple'|'mirror'|'wave'|'rain'|'comet'|'sparkle'|'heartbeat'|'split'|'bass-iris'|'spectral-loom'|'drum-marquee'|'pitch-ribbon';
export type AudioVisual = {effect:AudioEffect;color:string;colorMode:'single'|'colorful';palette?:string[]};
export const AUDIO_EFFECTS: ReadonlyArray<{id:AudioEffect;label:string;description:string;color?:string;colorMode?:AudioVisual['colorMode']}>;
