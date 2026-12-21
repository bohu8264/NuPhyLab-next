import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {runInNewContext} from 'node:vm';

// Test the same local script the transparent WebKit panel loads. Quantize
// the input to whole screen points before converting to portrait heights.
const source = readFileSync(new URL('../ui/public/anya/gestures.js', import.meta.url), 'utf8');
const Gestures = runInNewContext(source + '\nAnyaGestures');
const sizes = [110, 209, 220, 440];
function replay(samples, height = 209) {
  const gesture = new Gestures();
  const convert = n => Math.round(n * height) / height;
  const events = samples.map(([x,y,t]) => gesture.move(convert(x),convert(y),t));
  return [...events,gesture.finishRub(samples.at(-1)[2])].filter(Boolean);
}
function circle(direction, duration, radius, turns = 1) {
  const frames = Math.round(duration / 25);
  return Array.from({length: frames * turns + 1}, (_,i) => {
    const angle = direction * 2 * Math.PI * i / frames;
    return [radius * Math.cos(angle), .46 + .91 * radius * Math.sin(angle), i * duration / frames];
  });
}
function strokes(xs,y) {
  const points = [[xs[0],y,0]];
  for(let i=1; i<xs.length; i++) {
    for(let j=1; j<=10; j++) {
      points.push([xs[i-1]+(xs[i]-xs[i-1])*j/10, y+.02*Math.sin(j), points.length*24]);
    }
  }
  return points;
}

test('Anya follows clockwise and counterclockwise circles at several sizes and speeds', () => {
  for(const size of sizes) for(const direction of [-1,1]) {
    for(const ms of [340,900,1700,2800]) for(const radius of [.13,.28,.39,.58]) {
      assert.deepEqual(replay(circle(direction,ms,radius),size),['dizzy'],[size,direction,ms,radius].join(' / '));
    }
  }
});
test('standing Anya responds once at the crown, beside each hand or around the head', () => {
  for(const size of sizes) {
    for (const direction of [-1,1]) {
      const aroundHead = circle(direction,900,.145,2).map(([x,y,t])=>[x,y-.225,t]);
      assert.deepEqual(replay(aroundHead,size),['dizzy']);
      assert.deepEqual(replay(strokes([.27,.5,.27,.5].map(x=>x*direction),.32),size),[direction<0?'left':'right']);
    }
    assert.deepEqual(replay(strokes([-.11,.11,-.11],.155),size),['rub']);
    assert.deepEqual(replay(strokes([-.11,.11,-.11],.53),size),[]);
  }
});
test('a lateral approach can turn into a circle over the hair without triggering a rub', () => {
  for (const side of [-1,1]) for (const sign of [-1,1]) for (const radius of [.24,.33,.45]) {
    for (const start of [0,1,2,3,4,5]) {
      const samples = Array.from({length:61},(_,i)=>{
        const theta = start+sign*2*Math.PI*i/60;
        return [.045+radius*Math.cos(theta),.48+.89*radius*Math.sin(theta),200+16*i];
      });
      const [x,y] = samples[0];
      const approach = Array.from({length:10},(_,i)=>[1.35*side+(x-1.35*side)*i/10,.44+(y-.44)*i/10,i*20]);
      assert.deepEqual(replay([...approach,...samples]),['dizzy']);
    }
  }
});
test('one gesture stays consumed until the pointer pauses or leaves', () => {
  const loops = circle(1,800,.27,6);
  assert.deepEqual(replay(loops),['dizzy']);
  const afterBreak = circle(-1,800,.27).map(([x,y,t])=>[x,y,t+5200]);
  assert.deepEqual(replay([...loops,...afterBreak]),['dizzy','dizzy']);
  const g = new Gestures();
  const rub = strokes([-.21,.2,-.21],.22);
  for(let i=0; i<2; i++) {
    assert.deepEqual(rub.map(p=>g.move(...p)).filter(Boolean),[]);
    assert.equal(g.finishRub(rub.at(-1)[2]),'rub');
    assert.equal(g.finishRub(rub.at(-1)[2]),undefined);
    g.reset();
    assert.equal(g.finishRub(rub.at(-1)[2]),undefined);
  }
});
test('hair rub and either side wave are separate from each other and from orbit', () => {
  for (const size of sizes) {
    assert.deepEqual(replay(strokes([-.21,.21,-.21,.21],.21),size),['rub']);
    assert.deepEqual(replay(strokes([-.9,-.5,-.95,-.5],.44),size),['left']);
    assert.deepEqual(replay(strokes([.9,.5,.95,.5],.44),size),['right']);
  }
});
test('rest, jitter, a pass through the hair, retraced arcs and discontinuous samples have no reaction', () => {
  const half = circle(1,1000,.31).slice(0,21);
  const retraced = half.toReversed().map(([x,y],i)=>[x,y,525+25*i]);
  for(const path of [
    [[-1.2,.5,0],[0,.5,35],[0,.5,2400]], strokes([-.23,.24],.2),
    strokes([-.8,-.45,-.8],.34), strokes([-.94,1.1],.18),
    Array.from({length:250},(_,i)=>[.04*Math.sin(i),.2+.02*Math.cos(i),i*20]),
    [...half,...retraced], [...half,...circle(1,1000,.31).slice(21).map(([x,y,t])=>[x,y,t+400])],
  ]) assert.deepEqual(replay(path),[]);
});
