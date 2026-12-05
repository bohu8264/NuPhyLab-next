import assert from 'node:assert/strict';
import test from 'node:test';
import {AirPaintTrace,airPaintCanvas,airPaintFrame,airPaintAnimation} from '../shared/air-paint.mjs';
import {KEYBOARD_MODEL_IDS} from '../shared/keyboard-models.mjs';
import {renderAnimation} from '../shared/render-animation.mjs';
import {validateScene} from '../server/storage.mjs';

const top = {x:0,y:0,t:0,lift:true};
const right = {x:1,y:1,t:100,lift:false};
const black = '#000000';
function brightest(canvas,colors){
  return canvas.keys.reduce((a,b)=>colors[a.index]>colors[b.index]?a:b);
}
test('Air Painting follows the displayed layout, lifts on gaps, and leaves unmapped LEDs dark',()=>{
  for(const model of KEYBOARD_MODEL_IDS){
    const canvas=airPaintCanvas(model);
    const start=airPaintFrame(canvas,[top],0,'#ff0000','comet');
    assert.equal(brightest(canvas,start).y,0,model);
    const end=airPaintFrame(canvas,[{...right,t:0}],0,'#ff0000','comet');
    const bottom=brightest(canvas,end);
    assert.ok(bottom.y+bottom.h>=canvas.height-.1,model);
    const across=airPaintFrame(canvas,[top,right],100,'#ff0000','comet');
    const separate=airPaintFrame(canvas,[top,{...right,lift:true}],100,'#ff0000','comet');
    assert.ok(across.filter(c=>c!==black).length>separate.filter(c=>c!==black).length,model);
    const stale=airPaintFrame(canvas,[top,{...right,t:260}],260,'#ff0000','comet');
    assert.deepEqual(stale,airPaintFrame(canvas,[top,{...right,t:260,lift:true}],260,'#ff0000','comet'));
    const mapped=new Set(canvas.keys.map(k=>k.index));
    across.forEach((color,index)=>{if(!mapped.has(index))assert.equal(color,black);});
  }
});
test('Both brushes save as ordinary editable frames, replay identically, fade to black and fit the library limits',()=>{
  const points=Array.from({length:151},(_,i)=>({x:i/150,y:.35+.2*Math.sin(i/10),t:i*40,lift:i===0}));
  for(const model of KEYBOARD_MODEL_IDS){
    const canvas=airPaintCanvas(model);
    const animations=[];
    for(const brush of ['comet','ripple']){
      const scene=airPaintAnimation(canvas,points,6000,'#39d0fe',brush);
      const saved=validateScene({...scene,name:'Arc',modelId:model});
      assert.equal(saved.animation.frames.length,85);
      assert.ok(saved.colors.some(v=>v!==black));
      for(const t of [0,240,1680,2320,4960,6720]){
        const wanted=airPaintFrame(canvas,points,t,'#39d0fe',brush);
        assert.deepEqual(renderAnimation(saved.colors,saved.animation,t,canvas.keys),wanted);
      }
      assert.ok(saved.animation.frames.at(-1).colors.every(v=>v===black));
      assert.equal('points' in saved,false);
      animations.push(saved.animation.frames[20].colors);
    }
    assert.notDeepEqual(...animations);
  }
  assert.equal(airPaintAnimation(airPaintCanvas('air75-v3'),[],10,'#39d0fe','comet'),null);
});
test('Long recordings preserve timing, cap memory and editable frames, and reload after hours of strokes',()=>{
  const canvas=airPaintCanvas('air75-v3'), trace=new AirPaintTrace(), length=3*60*60*1000;
  for(let t=0;t<=length;t+=50)trace.add({t,x:(t%2000)/2000,y:.5,lift:t===0});
  assert.ok(trace.motion.points.length<=2*98305);assert.ok(trace.recent.length<35);
  const compiled=airPaintAnimation(canvas,trace,length,'#ff0000','ripple');
  const saved=validateScene({...compiled,name:'Long recording',modelId:'air75-v3'});
  assert.equal(saved.animation.timing,'recorded');assert.ok(saved.animation.frames.length<=120);
  const duration=saved.animation.frames.reduce((s,f)=>s+f.duration,0);
  assert.ok(duration>=length+720 && duration<=length+880);
  assert.ok(saved.animation.frames.at(-1).colors.every(c=>c===black));
  const gap=airPaintAnimation(canvas,[top,{...right,t:800,lift:true}],4000000,'#ffaabb','comet');
  assert.ok(gap.animation.frames.length<=120);
  assert.deepEqual(renderAnimation(gap.colors,gap.animation,1000000,canvas.keys),canvas.off);
  for (const brush of ['comet','ripple']) {
    const single=airPaintAnimation(canvas,[top],20*60*1000,'#ffffff',brush);
    assert.ok(single.colors.some(c=>c!==black));
    for (const t of [720,1600,11000,1000000]) {
      assert.deepEqual(renderAnimation(single.colors,single.animation,t,canvas.keys),canvas.off);
    }
    assert.ok(single.animation.frames.reduce((ms,f)=>ms+f.duration,0)>=20*60*1000);
  }
});
