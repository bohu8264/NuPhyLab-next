import test from 'node:test';
import assert from 'node:assert/strict';
import {KEY_EFFECT_PRESETS} from '../shared/key-effects.mjs';
import {KEYBOARD_MODEL_IDS, getKeyboardProfile} from '../shared/keyboard-models.mjs';
import {airLayout, blank, getLayoutModel, setLayoutModel} from '../shared/layout.mjs';
import {createTypingEffect, isTypingTrigger, typingEffectThumbnail, triggerPlaybackConfig, validateTrigger} from '../shared/trigger.mjs';
import {validateScene} from '../server/storage.mjs';
import {TriggerEffect} from '../server/trigger.mjs';
import {fakeService, until} from './helpers/fake-service.mjs';

const black = '#000000';
const lit = colors => colors.flatMap((color, index) => color === black ? [] : [index]);
const framesAt = [35, 160, 300, 480, 725, 940, 3500];

test('all designed triggers can be saved, normalized, and dimmed without changing the original scene', () => {
  assert.equal(new Set(KEY_EFFECT_PRESETS.map(({id}) => id)).size, 8);
  for (const {id, name} of KEY_EFFECT_PRESETS) {
    const input = {effect:id, speed:8, brightness:75};
    const saved = validateScene({name, colors:blank(), trigger:input});
    assert.ok(isTypingTrigger(saved.trigger));
    assert.equal(saved.trigger.effect, id);
    assert.equal(triggerPlaybackConfig(saved.trigger, {brightness:40}).brightness, 30);
    assert.deepEqual(input, {effect:id, speed:8, brightness:75});
    assert.throws(() => validateTrigger({...input, brightness:101}));
    assert.throws(() => validateTrigger({...input, color:'#ffffff'}));
    assert.throws(() => validateTrigger({...input, speed:0}));
  }
  for (const id of ['none', '__proto__', 'constructor']) {
    assert.equal(isTypingTrigger({effect:id}), false);
    assert.throws(() => validateTrigger({effect:id}));
    assert.equal(createTypingEffect(airLayout, id), null);
  }
});

for (const model of KEYBOARD_MODEL_IDS) {
  test(`${model} starts all eight motions at the pressed switch and shares every sampled frame with USB playback`, t => {
    const previous = getLayoutModel();
    t.after(() => setLayoutModel(previous));
    const keys = setLayoutModel(model);
    const {canvasCount, unmappedIndices} = getKeyboardProfile(model);
    for (const {id} of KEY_EFFECT_PRESETS) {
      const design = createTypingEffect(keys, id);
      for (const key of keys) {
        assert.ok(design.fire(key.code, 0));
        assert.deepEqual(lit(design.render(35)), [key.index], `${id} ${key.code}`);
        if (model === 'air65-v3' && id === 'rail-runner' && key.code === 'ShiftRight')
          assert.ok(lit(design.render(230)).length >= 3, 'the right Shift shares its neighbors’ row');
        design.clear();
      }
      for (const speed of [1, 4, 10]) {
        const config = validateTrigger({effect:id, speed, brightness:68});
        const usb = new TriggerEffect();
        assert.deepEqual(usb.start(blank(), config), blank());
        for (const key of ['F4','Space','NumpadEnter'].filter(code => keys.some(k => k.code === code))) {
          assert.ok(design.fire(key, 0)); assert.ok(usb.fire(0, key));
        }
        for (const ms of framesAt) {
          const now = ms * 4 / speed;
          const preview = design.render(now, config);
          assert.equal(preview.length, canvasCount);
          assert.deepEqual(usb.render(now), preview);
          assert.ok(unmappedIndices.every(i => preview[i] === black));
          if (ms === 3500) assert.ok(preview.every(c => c === black));
        }
        assert.equal(usb.snapshot().activeWaves, 0);
        assert.ok(usb.snapshot().armed);
      }
      const thumbnail = typingEffectThumbnail(keys, {effect:id, brightness:100});
      assert.ok(lit(thumbnail).length > 1, id + ' thumbnail');
      assert.deepEqual(lit(typingEffectThumbnail(keys, {effect:id, brightness:0})), []);
    }
  });
}

test('eight distinct spatial patterns, including two rail heads, two successive rings, and a returning satellite', () => {
  const index = code => airLayout.find(key => key.code === code).index;
  const key = 'KeyG', origin = index(key);
  const renders = Object.fromEntries(KEY_EFFECT_PRESETS.map(({id}) => {
    const engine = createTypingEffect(airLayout, id);
    engine.fire(key, 0);
    return [id, engine];
  }));
  const shapes = new Set(Object.values(renders).map(engine =>
    JSON.stringify([140,280,420,600,800].map(at => lit(engine.render(at))))));
  assert.equal(shapes.size, KEY_EFFECT_PRESETS.length, 'movement must differ even without color');
  const rails = createTypingEffect(airLayout, 'rail-runner');
  rails.fire(key, 0);
  const line = rails.render(260);
  const y = airLayout.find(k => k.code === key).y;
  assert.ok(lit(line).length >= 3);
  assert.ok(airLayout.every(k => k.y === y || line[k.index] === black));
  assert.notEqual(line[index('KeyD')], line[index('KeyJ')]);
  const echo = createTypingEffect(airLayout, 'echo-rings');
  echo.fire(key, 0);
  const neighbor = index('KeyH');
  assert.notEqual(echo.render(170)[neighbor], black);
  assert.equal(echo.render(325)[neighbor], black);
  assert.notEqual(echo.render(410)[neighbor], black);
  const orbit = createTypingEffect(airLayout, 'orbit-trail');
  orbit.fire(key, 0);
  assert.equal(orbit.render(600)[origin], black);
  assert.notEqual(orbit.render(1030)[origin], black);
});

test('repeated, overlapping and unknown presses retain bounded, independent trails', () => {
  for (const {id} of KEY_EFFECT_PRESETS) {
    const engine = createTypingEffect(airLayout, id);
    const other = createTypingEffect(airLayout, id);
    assert.equal(engine.fire('MissingKey', 0), false);
    engine.fire('KeyG', 0); other.fire('KeyG', 0);
    engine.fire('F4', 200);
    const at = 228;
    const combined = engine.render(at);
    const prior = other.render(at);
    for (const key of airLayout) for (const offset of [1,3,5])
      assert.ok(parseInt(combined[key.index].slice(offset,offset+2),16) >= parseInt(prior[key.index].slice(offset,offset+2),16));
    for (let i = 0; i < 150; i++) assert.ok(engine.fire(airLayout[i % airLayout.length].code, 250 + i));
    assert.equal(engine.activeWaves, 32);
    assert.ok(lit(engine.render(410)).length > 1);
    assert.deepEqual(lit(engine.render(4000)), []);
    assert.equal(engine.activeWaves, 0);
  }
});

test('each design routes real-service global F4 events to USB and stops cleanly', async t => {
  const service = await fakeService(t, {outputIdentity:{transport:'USB', protocolReady:true}});
  const command = async body => {
    const response = await service.command(body);
    assert.ok(response.ok, response.error); return response;
  };
  await command({op:'settings', settings:{codexEnabled:false,claudeEnabled:false,brightness:100}});
  const init = await service.state(), f4 = init.layout.find(key => key.code === 'F4').index;
  const space = init.layout.find(key => key.code === 'Space').index;
  let press = 0;
  for (const {id} of KEY_EFFECT_PRESETS) {
    const trigger = {effect:id, speed:10};
    assert.equal((await service.command({op:'triggerArm', trigger:{...trigger, brightness:0}, colors:blank()})).ok, false);
    await command({op:'triggerArm', trigger, colors:blank()});
    assert.equal((await service.state()).trigger.monitor, 'global');
    const cursor = (await service.operations()).length;
    await service.configure({trigger:++press, triggerKeyCode:118});
    await until(service.state, state => state.playback.framesSent && state.trigger.flashing, 'missing F4 '+id);
    await until(service.state, state => !state.trigger.flashing && state.trigger.activeWaves===0, 'missing fade '+id);
    const writes = (await service.operations()).slice(cursor).filter(op => op.op==='paint').map(op => op.colors);
    const first = writes.find(colors => lit(colors).length);
    assert.ok(first && first[f4]!==black && first[space]===black, id);
    assert.ok(writes.some(colors => lit(colors).length > 1), id+' motion');
    assert.deepEqual(lit(writes.at(-1)), []);
    await command({op:'triggerStop'});
  }
});
