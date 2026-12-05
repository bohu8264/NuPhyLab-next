import {hexToHsv} from './color.mjs';

const cache=new WeakMap();

// Ignore black and very dim edges. Repeated shades of the same hue contribute
// to one family, represented by its brightest real sample. Rank by total light
// across frames, then return the selected colors in first-appearance order.
function representativeColors(frames) {
  let peakChannel=0;
  for(const colors of frames)for(const color of colors){
    const rgb=Number.parseInt(color.slice(1),16);
    peakChannel=Math.max(peakChannel,rgb>>>16,(rgb>>>8)&255,rgb&255);
  }
  const minimumValue=peakChannel/255*.10;
  const families=new Map();
  for(const colors of frames)for(const color of colors){
    if(color==='#000000')continue;
    const {h,s,v}=hexToHsv(color);
    if(v<minimumValue)continue;
    const bin=s<.12?-1:Math.round(h/20)%18;
    const family=families.get(bin)??{color,weight:0,peak:0,first:families.size};
    family.weight+=v*v;
    if(v>family.peak){family.color=color.toLowerCase();family.peak=v;}
    families.set(bin,family);
  }
  const ranked=[...families.values()].sort((a,b)=>b.weight-a.weight);
  const chosen=[];
  for(const candidate of ranked){
    if(candidate.weight<ranked[0].weight*.025)break;
    const tone=hexToHsv(candidate.color);
    const distinct=chosen.every(previous=>{
      const other=hexToHsv(previous.color);
      if(tone.s<.12||other.s<.12)return Math.abs(tone.s-other.s)>.23;
      const distance=Math.abs(tone.h-other.h);
      return Math.min(distance,360-distance)>=33 || Math.abs(tone.s-other.s)>.38;
    });
    if(distinct)chosen.push(candidate);
    if(chosen.length===4)break;
  }
  const palette=chosen.sort((a,b)=>a.first-b.first).map(item=>item.color);
  return Object.freeze(palette);
}

export function artworkSourceColors(colors, frames) {
  const key=frames?.length?frames:colors;
  let palette=cache.get(key);
  if(!palette){
    palette=representativeColors(frames?.length?frames.map(frame=>frame.colors):[colors]);
    cache.set(key,palette);
  }
  return palette;
}
