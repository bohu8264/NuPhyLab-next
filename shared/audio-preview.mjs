import {AudioLightRenderer, DEFAULT_AUDIO} from './audio-light-renderer.mjs';

// A local, repeatable 120 BPM drum and melody phrase, expressed in exactly the
// eight frequency bands supplied by native capture. No audio device is used.
function demoSample(ms) {
  const beat=Math.floor(ms/500), age=ms%500;
  const kick=(beat%2===0?.46:.18)*Math.exp(-age/100);
  const snare=(beat%2===1?.36:.05)*Math.exp(-age/105);
  const hat=.13*Math.exp(-(ms%250)/65);
  const noteBand=[2,4,3,5,4,6,5,3][beat%8];
  const bands=[kick*.75,kick,snare*.6,snare,snare*.65,hat*.5,hat,hat*.8];
  bands[noteBand]+=.21*Math.exp(-age/230);
  return {rms:Math.hypot(...bands)*.64,bands};
}

export function createAudioPreview(keys, visual) {
  const config={...DEFAULT_AUDIO,...visual};
  const renderer=new AudioLightRenderer();
  let rendered=-1, frame=[];
  return {
    render(elapsedMs) {
      const step=Math.floor((Number.isFinite(elapsedMs)?Math.max(0,elapsedMs):0)%4000/50);
      if(step<rendered){renderer.reset();rendered=-1;}
      // A delayed animation callback can jump ahead or rewind. Sampling at a
      // fixed cadence keeps the thumbnail, the detail view and seeks identical.
      for(let i=rendered+1;i<=step;i++){
        const ms=i*50;
        renderer.feed(demoSample(ms));
        frame=renderer.render(config,ms,false,keys);
      }
      rendered=step;
      return frame;
    },
  };
}

const thumbnails=new WeakMap();
export function audioThumbnail(keys, visual) {
  let cache=thumbnails.get(keys);
  if(!cache){cache=new Map();thumbnails.set(keys,cache);}
  const id=[visual.effect,visual.colorMode,visual.color,...(visual.palette ?? [])].join('/');
  if(!cache.has(id)){
    if(cache.size>=64)cache.delete(cache.keys().next().value);
    cache.set(id,createAudioPreview(keys,visual).render(600));
  }
  return [...cache.get(id)];
}
