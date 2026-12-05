import assert from 'node:assert/strict';
import {test} from 'node:test';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {mkdtemp,rm} from 'node:fs/promises';
import {AirPaintTrace,airPaintAnimation,airPaintCanvas,airPaintFrame} from '../shared/air-paint.mjs';
import {validAirPaintMotion, motionWindow} from '../shared/air-paint-motion.mjs';
import {renderAnimation} from '../shared/render-animation.mjs';
import {Store,validateAnimation} from '../server/storage.mjs';
import {KEYBOARD_MODEL_IDS} from '../shared/keyboard-models.mjs';

function trajectory() {
  const trace=new AirPaintTrace(), points=[];
  for (let t=0;t<=44500;t+=40) {
    if (t>12320 && t<16200) continue;
    trace.add({t,x:.5+.42*Math.sin(t/680), y:.5+.43*Math.cos(t/370),lift:t===0||t===16200});
    points.push(trace.recent.at(-1));
  }
  return {trace,points};
}
for (const brush of ['comet','ripple']) {
  test(brush+' replays the live brush between editing frames, after save, reopen and import',async t=>{
    const dir=await mkdtemp(path.join(tmpdir(),'nuphy-air-replay-'));
    t.after(()=>rm(dir,{recursive:true,force:true}));
    const {trace,points}=trajectory();
    const store=await new Store(dir).load();
    for (const model of KEYBOARD_MODEL_IDS) {
      const canvas=airPaintCanvas(model);
      const compiled=airPaintAnimation(canvas,trace,48000,'#4195fe',brush);
      const scene=await store.saveScene({...compiled,name:'Strokes',modelId:model});
      const file=JSON.parse(JSON.stringify(scene));
      const reopened=await new Store(dir).load();
      const saved=reopened.data.scenes.find(e=>e.id===scene.id);
      assert.deepEqual(saved.animation,file.animation);
      if(model==='air75-v3'){
        await reopened.importScenes([file]);
        assert.deepEqual(reopened.data.scenes[0].animation,file.animation);
      }
      const art=saved.animation;
      assert.ok(art.frames[0].duration>=320 && art.frames.length<=120);
      assert.ok(art.airPaint.points.length/2===points.length);
      const distinct=new Set();
      for (const at of [0,35,67,99,132,165,198,231,266,300,332,364,1601,12112,12671,13600,15101,16199,16237,16776,33329,44763,45530,47500]){
        const live=airPaintFrame(canvas,points,at,'#4195fe',brush);
        const playback=renderAnimation(saved.colors,art,at,canvas.keys);
        // Position quantization is less than a millionth of a key unit.
        for (const k of canvas.keys) for (const offset of [1,3,5])
          assert.ok(Math.abs(parseInt(live[k.index].slice(offset,offset+2),16)-parseInt(playback[k.index].slice(offset,offset+2),16))<=1);
        if (at<370) distinct.add(playback.join(''));
      }
      assert.ok(distinct.size>=10);
    }
  });
}
test('frame timing, edits, duplication and recoloring respect the recorded source range',()=>{
  const canvas=airPaintCanvas('air75-v3'), {trace}=trajectory(), scene=airPaintAnimation(canvas,trace,44800,'#ff0000','comet');
  const art=scene.animation, [first,second]=art.frames, at=111;
  const render=(a,t)=>renderAnimation(scene.colors,validateAnimation(a),t,canvas.keys);
  const sample=render(art,at);
  const changed={...art,frames:[{...first,duration:first.duration*2},second,{...first}]};
  assert.deepEqual(render(changed,at*2),sample);
  assert.deepEqual(render(changed,first.duration*2+second.duration+at),sample);
  assert.deepEqual(render({...art,speed:8},at/2),sample);
  assert.deepEqual(render({...art,frames:[{colors:canvas.off,duration:first.duration},second]},at),canvas.off);
  assert.ok(render({...art,colorOverride:'#00ff00'},at).some(c=>parseInt(c.slice(3,5),16)>0));
  assert.ok(render({...art,brightness:0},at).every(c=>c==='#000000'));
  for(const points of [[0,1,0,2],[2,-1],[0,Number.MAX_SAFE_INTEGER],[0,1,3]]) {
    assert.throws(()=>validateAnimation({...art,airPaint:{...art.airPaint,points}}));
  }
  assert.throws(()=>validateAnimation({...art,frames:[{...first,airPaintRange:[-1,500]}]}));
});
test('legacy discrete art opts in to smooth transitions without overwriting source colors or long pauses',()=>{
  const canvas=airPaintCanvas('air75-v3'), light=canvas.off.map(()=> '#ffffff');
  const old={effect:'frames',loop:true,frames:[{duration:320,colors:light},{duration:2400,colors:canvas.off},{duration:80,colors:light}]};
  const render=(a,time)=>renderAnimation(light,validateAnimation(a),time,canvas.keys)[0];
  assert.equal(render(old,160),'#ffffff');
  const smooth={...old,frameBlend:true};
  assert.equal(render(smooth,160),'#808080');assert.equal(render(smooth,1800),'#000000');
  assert.equal(render(smooth,2680),'#808080');assert.equal(render(smooth,2730),'#ffffff');
  assert.deepEqual(smooth.frames,old.frames);
});
test('thinning keeps pen lifts and produces continuous motion in a multi-hour painting',()=>{
  const trace=new AirPaintTrace();const lift=40*196601;
  for(let t=0;t<=8000000;t+=40) trace.add({t,x:t<lift?.25:.75,y:.5,lift:t===0||t===lift});
  const motion=trace.motion.snapshot('comet','#6699cc');
  assert.ok(validAirPaintMotion(motion) && motion.resampled && motion.points.length/2<=98305);
  const window=motionWindow(motion,lift+500,720);
  assert.ok(window.some(p=>p.x>.7&&p.lift));assert.ok(window.every(p=>p.x>.7||p.x<.3));
  assert.ok(window.every((p,i)=>!i||p.t>=window[i-1].t));
});
