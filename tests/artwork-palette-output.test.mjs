import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp, rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {Store, validateAnimation} from '../server/storage.mjs';
import {getLayoutForModel} from '../shared/layout.mjs';
import {KEYBOARD_MODEL_IDS} from '../shared/keyboard-models.mjs';
import {createPresets} from '../shared/presets.mjs';
import {applyArtworkAppearance, renderAnimation} from '../shared/render-animation.mjs';
import {createTypingEffect} from '../shared/trigger.mjs';

test('single-color frames preserve the breathing envelope and keep source pixels editable', () => {
  const keys = getLayoutForModel();
  const scene = createPresets(keys).find(preset => preset.id === 'star');
  const baseline = structuredClone(scene);
  const animation = {...scene.animation, colorMode:'single', color:'#00ff00', colorOverride:'#ff0000', brightness:50};
  let levels = new Set();
  for (const time of [0,260,610,920]) {
    const raw = renderAnimation(scene.colors, scene.animation, time, keys);
    const painted = renderAnimation(scene.colors, animation, time, keys);
    raw.forEach((rgb,i) => {
      const intensity = Math.max(...[1,3,5].map(start=>parseInt(rgb.slice(start,start+2),16)));
      assert.equal(painted[i], '#00' + Math.round(intensity*.5).toString(16).padStart(2,'0') + '00');
      levels.add(painted[i]);
    });
  }
  assert.ok(levels.size>5, 'shading still changes');
  assert.deepEqual(scene, baseline);
});

test('palettes persist through save, reopen and export/import and render on each keyboard', async t => {
  const dir = await mkdtemp(path.join(tmpdir(),'nuphy-palette-roundtrip-'));
  t.after(()=>rm(dir,{force:true,recursive:true}));
  const store = await new Store(dir).load();
  for (const model of KEYBOARD_MODEL_IDS) {
    const keys=getLayoutForModel(model);
    const scene=createPresets(keys).find(p=>p.id==='tidal-arc');
    const animation={...scene.animation,colorMode:'colorful',palette:['#ff0000','#00ff00','#0000ff'],color:'#abc123'};
    const work=await store.saveScene({modelId:model,name:scene.name,colors:scene.colors,animation});
    const reopened=(await new Store(dir).load()).data.scenes.find(s=>s.id===work.id);
    assert.deepEqual(reopened.animation.palette,animation.palette);
    assert.equal(reopened.animation.color,animation.color);
    const repaint = (style,at) => renderAnimation(reopened.colors,{...reopened.animation,...style},at,keys);
    const initial=repaint({},1280);
    assert.notDeepEqual(initial,repaint({palette:['#ffee00','#ff9900']},1280));
    assert.notDeepEqual(initial,repaint({},1920));
    assert.deepEqual(applyArtworkAppearance(scene.colors,animation,keys),renderAnimation(scene.colors,{...animation,effect:'static'},0,keys));
    assert.notDeepEqual(initial,renderAnimation(scene.colors,scene.animation,1280,keys));
    assert.ok(initial.every((c,i)=>scene.animation.frames[Math.floor(1280/scene.animation.frames[0].duration)%scene.animation.frames.length].colors[i].toLowerCase()!=='#000000'||c==='#000000'));
  }
  const first=store.data.scenes[0];
  await store.importScenes([{...JSON.parse(JSON.stringify(first)),name:'Palette import'}]);
  assert.deepEqual((await new Store(dir).load()).data.scenes.find(s=>s.name==='Palette import').animation.palette,first.animation.palette);
  for (const palette of [[],['#aaaaaa'],['#invalid','#000000'],Array(9).fill('#000000')])
    assert.throws(()=>validateAnimation({colorMode:'colorful',palette}));
});

test('a blank rainbow wave travels in both explicit color modes and respects dark palette stops', () => {
  const keys=getLayoutForModel();
  const base=Array(84).fill('#000000');
  for (const options of [{colorMode:'single',color:'#ff0000'},{colorMode:'colorful',palette:['#ff0000','#000000','#ff0000']}]) {
    const a={effect:'wave',speed:4,...options};
    const first=renderAnimation(base,a,0,keys);
    assert.ok(new Set(first).size>5);assert.notDeepEqual(first,renderAnimation(base,a,450,keys));
    assert.ok(first.every(rgb=>/^#[\da-f]{2}0000$/i.test(rgb)));
  }
});

test('Prism Relay launches at the pressed key before splitting in both directions across the top row', () => {
  const keys=getLayoutForModel();
  const engine=createTypingEffect(keys,'prism-relay');
  const source=keys.find(k=>k.code==='KeyG');
  assert.ok(engine.fire(source.code,0));
  assert.deepEqual(engine.render(25).flatMap((s,i)=>s!=='#000000'?[i]:[]),[source.index]);
  const top=keys.filter(k=>k.y===Math.min(...keys.map(k=>k.y)));
  assert.ok(top.every(k=>engine.render(70)[k.index]==='#000000'));
  const after=engine.render(435);
  for(const side of [-1,1])assert.ok(top.some(k=>(k.x-source.x)*side>2 && after[k.index]!=='#000000'));
  assert.ok(engine.render(1800).every(s=>s==='#000000'));
});

test('editing one multicolor stop changes the outgoing sparks and leaves the return sweep intact', async () => {
  const {artworkSourceColors} = await import('../shared/effect-source-colors.mjs');
  const keys = getLayoutForModel();
  const scene = createPresets(keys).find(preset => preset.id === 'star-ferry');
  const palette = artworkSourceColors(scene.colors, scene.animation.frames);
  assert.equal(palette.length, 2);
  const elapsed = fraction => fraction * scene.animation.frames.length * scene.animation.frames[0].duration;
  const render = (colors, fraction) => renderAnimation(scene.colors, {
    ...scene.animation, colorMode: 'colorful', palette: colors,
  }, elapsed(fraction), keys);
  const edited = ['#00ff00', palette[1]];
  const outward = render(edited, 0.25);
  assert.ok(outward.some(color => color !== '#000000'));
  assert.ok(outward.every(color => /^#00[0-9a-f]{2}00$/i.test(color)));
  assert.notDeepEqual(outward, render(palette, 0.25));
  const sweep = render(edited, 0.78);
  assert.ok(sweep.some(color => color !== '#000000'));
  assert.deepEqual(sweep, render(palette, 0.78));
  assert.deepEqual(sweep, renderAnimation(scene.colors, scene.animation, elapsed(0.78), keys));
});
