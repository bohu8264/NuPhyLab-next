import test from 'node:test';
import assert from 'node:assert/strict';
import {fakeService, until} from './helpers/fake-service.mjs';
import {getKeyboardProfile} from '../shared/keyboard-models.mjs';
import {typingKeysForTrigger} from '../shared/trigger.mjs';
import {AURORA_BLOOM_DURATION_MS} from '../shared/aurora-bloom.mjs';

const aurora = {effect: 'aurora-bloom', speed: 4};
const black = '#000000';
const settings = {
  brightness: 100, codexEnabled: false, claudeEnabled: false,
  quotaSideEnabled: false, lightDurationMs: 0, lightIdleMs: 0,
};
const isDark = state => state.colors.every(color => color === black);
const litAt = (state, code) => state.colors[state.layout.find(key => key.code === code).index] !== black;
async function command(service, body) {
  const response = await service.command(body);
  assert.equal(response.ok, true, JSON.stringify(response));
  return response.result;
}

test('Aurora starts at each mapped key, including the native keypad, then returns to dark without disarming', async t => {
  const modelId = 'air100-v3';
  const profile = getKeyboardProfile(modelId);
  const service = await fakeService(t, {modelId, firmwareVersion: profile.qualifiedFirmware});
  await command(service, {op: 'settings', settings});
  const colors = Array(profile.canvasCount).fill(black);
  await command(service, {op: 'triggerArm', colors, trigger: aurora});
  const waiting = await service.state();
  assert.equal(waiting.trigger.monitor, 'global');
  assert.equal(waiting.trigger.activeWaves, 0);
  assert.ok(isDark(waiting));
  const monitor = (await service.operations()).findLast(op => op.op === 'triggerMonitor' && op.enabled);
  const keys = typingKeysForTrigger(aurora).filter(key => waiting.layout.some(position => position.code === key.code));
  assert.equal(monitor.mode, 'typing');
  assert.deepEqual(monitor.keyCodes, keys.map(key => key.keyCode));
  assert.ok(monitor.keyCodes.length > 96);

  await command(service, {op: 'triggerFire', code: 'KeyA'});
  await until(service.state, state => litAt(state, 'KeyA'), 'left-side click did not start Aurora');
  const secondPress = performance.now();
  await service.configure({trigger: 1, triggerKeyCode: 0x57});
  const overlap = await until(service.state, state => state.trigger.activeWaves === 2 &&
    litAt(state, 'KeyA') && litAt(state, 'Numpad5'), 'native keypad and left-side origins did not overlap');
  assert.ok(profile.unmappedIndices.every(index => overlap.colors[index] === black));
  const finished = await until(service.state, state => isDark(state) && state.trigger.activeWaves === 0, 'Aurora did not fade');
  assert.ok(performance.now() - secondPress >= AURORA_BLOOM_DURATION_MS - 50, 'another press truncated the second bloom');
  const writes = (await service.operations()).filter(op => op.op === 'paint');
  assert.ok(writes.some(frame => frame.colors.some(color => color !== black)));
  assert.ok(writes.at(-1).colors.every(color => color === black), 'the last frame sent to the keyboard must be black');
  assert.equal(finished.trigger.armed, true);
  assert.equal(finished.playback.playing, false);
  await command(service, {op: 'triggerStop'});
  const stopped = await service.state();
  assert.equal(stopped.trigger.monitor, 'off');
  assert.equal(stopped.trigger.armed, false);
  assert.ok(isDark(stopped));
});

test('Aurora window fallback waits for an actual mapped key and uses effective artwork brightness', async t => {
  const service = await fakeService(t, {denyMonitor: true});
  await command(service, {op: 'settings', settings});
  const colors = Array(getKeyboardProfile().canvasCount).fill(black);
  assert.equal((await service.command({op: 'triggerArm', colors, trigger: {...aurora, brightness: 0}})).ok, false);
  await command(service, {op: 'triggerArm', colors, trigger: {...aurora, brightness: 25}});
  assert.equal((await service.state()).trigger.monitor, 'window');
  await command(service, {op: 'triggerKey', code: 'Unknown'});
  assert.equal((await service.state()).trigger.activeWaves, 0);
  await command(service, {op: 'triggerKey', code: 'F13'});
  const frame = await until(service.state, state => litAt(state, 'PrintScreen'), 'window F13 did not target PrintScreen');
  assert.ok(frame.colors.every(hex => [1, 3, 5].every(offset => Number.parseInt(hex.slice(offset, offset + 2), 16) <= 64)));
});

test('both interactive effects accept native F1–F12, keypad, and navigation positions on a full-size board', async t => {
  const modelId = 'node100-hp';
  const profile = getKeyboardProfile(modelId);
  const service = await fakeService(t, {modelId, firmwareVersion: profile.qualifiedFirmware});
  await command(service, {op: 'settings', settings});
  const colors = Array(profile.canvasCount).fill(black);
  const virtualKeys = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111];
  const positions = [
    ...virtualKeys.map((vk, i) => [vk, `F${i + 1}`]),
    [0x57, 'Numpad5'], [107, 'ScrollLock'], [113, 'Pause'], [0x0c0192, 'LaunchCalculator'],
  ];
  let press = 0;
  for (const effect of ['cross', 'aurora-bloom']) {
    for (const [vk, code] of positions) {
      await command(service, {op:'triggerArm', colors, trigger:{effect, speed:4}});
      if (code === 'F1') {
        const monitor = (await service.operations()).findLast(op => op.op === 'triggerMonitor' && op.enabled);
        assert.ok(positions.every(([keyCode]) => monitor.keyCodes.includes(keyCode)));
      }
      await service.configure({trigger: ++press, triggerKeyCode: vk});
      await until(service.state, state => state.trigger.activeWaves === 1 && litAt(state, code),
        `${effect} did not illuminate its native ${code} position`);
    }
    await command(service, {op: 'triggerStop'});
  }
});

test('a Studio canvas click plays only the current editor, effect and USB session', async t => {
  const service = await fakeService(t, {outputIdentity:{transport:'USB', protocolReady:true}});
  const colors = Array(getKeyboardProfile().canvasCount).fill(black);
  const session = (await service.state()).device.connectionSessionId;
  const owner = {editorId:'studio-current', connectionSessionId:session};
  await command(service, {op:'triggerArm', colors, trigger:aurora, ...owner});
  const click = {op:'triggerFire', code:'F4', expectedEffect:aurora.effect, ...owner};
  for (const invalid of [{editorId:undefined}, {editorId:'closed-editor'}, {expectedEffect:'cross'},
                         {connectionSessionId:undefined}, {connectionSessionId:'other-connection'}]) {
    assert.equal((await service.command({...click, ...invalid})).ok, false);
  }
  assert.equal((await service.state()).trigger.activeWaves, 0);
  await command(service, click);
  await until(service.state, state => litAt(state, 'F4') && !litAt(state, 'Space'), 'F4 click did not start at the top row');
});

test('preview calibration only reads the currently connected, supported USB keyboard', async t => {
  const active = Array(98).fill(0);
  active[1] = 105;
  const factory = Array(98).fill(0);
  factory[1] = 58;
  const keyMap = {readOnly:true, geometryVerified:true, locationId:123, productId:0x1028, mode:0, firmwareVersion:'2.0.0.7',
    defaults:[factory, factory], active};
  const service = await fakeService(t, {keymap:{...keyMap, modelId:'air75-v3', functionKeyLease:false},
    storedSettings:{codexEnabled:false, claudeEnabled:false}, outputIdentity:{transport:'USB', protocolReady:true, productId:0x1028}});
  const session = (await service.state()).device.connectionSessionId;
  const cursor = (await service.operations()).length;
  const getMap = (connectionSessionId = session) => command(service, {op:'typingLightPreviewMap', connectionSessionId});
  assert.deepEqual(await getMap('previous-device'), {connectionSessionId:session, keyMap:null});
  assert.equal((await service.operations()).slice(cursor).some(op => op.op === 'readKeymap'), false);
  assert.deepEqual(await getMap(), {connectionSessionId:session, keyMap});
  const relevant = (await service.operations()).slice(cursor).filter(op =>
    ['readKeymap','connect','arm','prepareFunctionKey','adaptKeys','paint','triggerMonitor'].includes(op.op));
  assert.deepEqual(relevant.map(op => op.op), ['readKeymap']);
  await service.configure({keymapReadError:'HID_TIMEOUT'});
  assert.deepEqual(await getMap(), {connectionSessionId:session, keyMap:null, retryable:true});
  await service.configure({keymapReadError:'KEYMAP_UNSUPPORTED'});
  assert.deepEqual(await getMap(), {connectionSessionId:session, keyMap:null});
  await service.configure({keymapReadError:null});
  assert.deepEqual(await getMap(), {connectionSessionId:session, keyMap});
  await service.configure({keymap:{...keyMap, modelId:'kick75'}});
  assert.equal((await getMap()).keyMap, null);
  await command(service, {op:'disconnect'});
  const offlineCursor = (await service.operations()).length;
  assert.equal((await getMap()).keyMap, null);
  assert.equal((await service.operations()).slice(offlineCursor).some(op => ['connect','readKeymap','arm'].includes(op.op)), false);
});
