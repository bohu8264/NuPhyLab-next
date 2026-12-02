import test from 'node:test';
import assert from 'node:assert/strict';
import {AudioSession} from '../server/audio.mjs';
import {AUDIO_EFFECTS} from '../shared/audio-effects.mjs';
import {DEFAULT_AUDIO} from '../shared/audio-reactive.mjs';
import {audioThumbnail,createAudioPreview} from '../shared/audio-preview.mjs';
import {airLayout,getLayoutForModel,getLayoutModel} from '../shared/layout.mjs';
import {KEYBOARD_MODELS} from '../shared/keyboard-models.mjs';

test('library sound previews use each scene layout, can rewind, and require no connected input',()=>{
  const originalModel=getLayoutModel();
  for(const [id,profile] of Object.entries(KEYBOARD_MODELS)){
    const layout=getLayoutForModel(id);
    for(const {id:effect,color=DEFAULT_AUDIO.color,colorMode='colorful'} of AUDIO_EFFECTS){
      const visual={effect,color,colorMode};
      const preview=createAudioPreview(layout,visual);
      const cover=audioThumbnail(layout,visual);
      assert.equal(cover.length,profile.canvasCount,id+' '+effect);
      assert.ok(cover.some(c=>c!=='#000000'),id+' '+effect);
      for(const key of layout.filter(item=>item.controllable===false))assert.equal(cover[key.index],'#000000');
      for(const index of profile.unmappedIndices)assert.equal(cover[index],'#000000');
      assert.deepEqual(preview.render(600),cover);
      const later=preview.render(1100);
      assert.notDeepEqual(later,cover,id+' '+effect+' animation');
      assert.deepEqual(preview.render(4600),cover);
      cover[0]='MUTATED';
      assert.notEqual(audioThumbnail(layout,visual)[0],'MUTATED');
    }
  }
  assert.equal(getLayoutModel(),originalModel);
});

function sessionFrames(effect,envelope,duration){
  let clock=0;
  const config={...DEFAULT_AUDIO,effect,color:'#ffffff'};
  const audio=new AudioSession(()=>clock);
  audio.inventory({systemSupported:true,devices:[]});
  audio.start(config);
  const frames=[];
  for(;clock<=duration;clock+=50){
    const sample=envelope(clock);
    audio.ingest({session:audio.session,status:'listening',...sample});
    frames.push(audio.render(config));
  }
  return frames;
}
function sound(band,rms){
  return {rms,bands:Array.from({length:8},(_,i)=>i===band?rms:0)};
}
function weight(frame,index){return Number.parseInt(frame[index].slice(1,3),16)/255;}
function weighted(frame,position){
  let sum=0,energy=0;
  for(const k of airLayout){
    const w=weight(frame,k.index);
    sum+=position(k.x+k.w/2,k.y+k.h/2)*w;energy+=w;
  }
  assert.ok(energy>1);
  return sum/energy;
}

test('captured bands change the iris radius, weave orientation and ribbon height at identical loudness',()=>{
  const frames=effect=>[0,7].map(band=>sessionFrames(effect,()=>sound(band,.6),300).at(-1));
  const [lowRing,highRing]=frames('bass-iris'),radius=(x,y)=>Math.hypot((x-8)/1.8,y-3);
  assert.ok(weighted(lowRing,radius)>weighted(highRing,radius)+.8);
  const [lowWeave,highWeave]=frames('spectral-loom');
  const bright=(frame,i)=>weight(frame,i)>.25;
  const either=airLayout.filter(k=>bright(lowWeave,k.index)||bright(highWeave,k.index));
  const both=either.filter(k=>bright(lowWeave,k.index)&&bright(highWeave,k.index));
  assert.ok(either.length>10);assert.ok(both.length/either.length<.45);
  const [lowRibbon,highRibbon]=frames('pitch-ribbon');
  assert.ok(weighted(lowRibbon,(_x,y)=>y)>weighted(highRibbon,(_x,y)=>y)+2);
});

test('each onset steps the marquee around the rim, with silence fading all four new designs to black',()=>{
  const fx='drum-marquee';
  const frames=sessionFrames(fx,ms=>sound(0,ms%500<100?.55:.02),600);
  const brightest=frame=>frame.indexOf([...frame].sort().at(-1));
  assert.notEqual(brightest(frames[0]),brightest(frames[10]));
  for(const frame of frames){
    const middle=airLayout.filter(k=>k.x>=2&&k.x<14&&k.y>=2&&k.y<4);
    assert.ok(middle.every(k=>frame[k.index]==='#000000'));
  }
  for(const effect of ['bass-iris','spectral-loom',fx,'pitch-ribbon']){
    const decay=sessionFrames(effect,ms=>sound(3,ms<=150?.48:0),3500);
    assert.ok(decay.slice(0,4).some(frame=>frame.some(c=>c!=='#000000')),effect+' has midrange response');
    assert.ok(decay.at(-1).every(c=>c==='#000000'),effect+' returns to black');
  }
});
