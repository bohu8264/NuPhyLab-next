import test from 'node:test';
import assert from 'node:assert/strict';
import {deriveConnectionDisplay} from '../shared/connection-display.mjs';
import * as deviceStatus from '../shared/device-status.mjs';
import {createVMEnvironment, deferred} from './helpers/source-ui-vm.mjs';

const turn = () => new Promise(resolve => setImmediate(resolve));
const snapshot = (revision, {ready = true, enabled = true, mode = 'idle'} = {}) => ({
  device: {connected: true, modelId: 'air75-v3', readOnly: !ready, protocolReady: ready, capabilities: {perKey: ready}},
  firmware: {compatible: true}, playback: {mode}, layout: [{code: 'F1', index: 0}],
  codex: {keys: {enabled, bindingScope: 'all', bindings: [{code: 'F1', keyCode: 122}], revision}},
});

async function fixture(state, {strict = false} = {}) {
  const messages = [], effects = [];
  const f = {state, commands: [], fetchState: () => f.state, reply: () => true};
  const env = createVMEnvironment({'../../shared/device-status.mjs':deviceStatus, './KeyRecoveryPanel': {friendlyConnectionError: text => text}}, {globals: {
    fetch: async (url, options) => {
      if (url.split('?')[0] === '/api/state') return {ok: true, json: () => f.fetchState(url)};
      if (url === '/api/layout') return {ok: true, json: () => []};
      if (url === '/api/command') {
        f.commands.push(JSON.parse(options.body));
        return {ok: true, json: () => ({result: 'done'})};
      }
      throw Error('Unexpected request: ' + url);
    },
  }});
  const bridge = {postMessage: message => { messages.push(message); return f.reply(message); }};
  env.window.webkit = {messageHandlers: {codexKeys: bridge}};
  if (strict) {
    // React StrictMode cleans up and reinstalls all mount effects with the same refs.
    // Reinstall in order so the original HTTP responses may arrive in either lifetime.
    const react = env.modules.react;
    env.modules.react = {...react, useEffect: (setup, deps) => react.useEffect(() => {
      const entry = {setup, cleanup: setup()};
      effects.push(entry);
      return () => entry.cleanup?.();
    }, deps)};
  }
  env.modules['./codexKeys'] = (await env.load(new URL('../ui/src/codexKeys.ts', import.meta.url))).exports;
  const {exports: {useAirApi}} = await env.load(new URL('../ui/src/api.ts', import.meta.url));
  const notify = () => {};
  const mount = () => env.mount(() => useAirApi(notify));
  const poll = () => {
    assert.equal(env.timers.size, 1, 'exactly one state poll scheduled');
    const [[id, callback]] = env.timers;
    env.timers.delete(id);
    return callback();
  };
  const strictReplay = () => {
    for (const entry of effects) entry.cleanup?.();
    for (const entry of effects) entry.cleanup = entry.setup();
  };
  return Object.assign(f, {env, mount, bridge, messages, poll, strictReplay});
}

test('restoring visibility refreshes immediately without overlapping a pending poll or reviving an unmounted view', async () => {
  const f=await fixture(snapshot(1,{mode:'trigger'}));
  const ui=f.mount();
  await turn();
  let requests=0;
  const pending=deferred();
  f.fetchState=()=>{requests++;return pending.promise;};
  f.env.document.hidden=true;
  f.env.document.dispatchEvent({type:'visibilitychange'});
  assert.equal(requests,0);
  f.env.document.hidden=false;
  f.env.document.dispatchEvent({type:'visibilitychange'});
  f.env.document.dispatchEvent({type:'visibilitychange'});
  await turn();
  assert.equal(requests,1);
  assert.equal(f.env.timers.size,0);
  pending.resolve(snapshot(2));await turn();
  assert.equal(ui.render().state.codex.keys.revision,2);
  assert.equal(f.env.timers.size,1);
  ui.unmount();
  f.env.document.dispatchEvent({type:'visibilitychange'});
  assert.equal(requests,1);
  assert.equal(f.env.timers.size,0);
});

test('a delayed lighting action belongs to the USB connection where the user started it', async t => {
  const first = snapshot(1);
  first.device.connectionSessionId = 'first-board';
  const f = await fixture(first);
  const ui = f.mount(); t.after(() => ui.unmount());
  await turn();
  const earlier = ui.render().command;
  f.state = snapshot(2);
  f.state.device.connectionSessionId = 'second-board';
  await f.poll();
  const current = ui.render().command;
  for (const op of ['preview','play','triggerArm','nativeLighting','audioStart','stop','restore','gameInput']) {
    await earlier({op});
    assert.deepEqual(f.commands.at(-1), {op,connectionSessionId:'first-board'});
  }
  await current({op:'play'});
  assert.equal(f.commands.at(-1).connectionSessionId, 'second-board');
  await current({op:'play',connectionSessionId:'first-board'});
  assert.equal(f.commands.at(-1).connectionSessionId, 'first-board');
  await current({op:'settings',settings:{language:'en'}});
  assert.equal(Object.hasOwn(f.commands.at(-1),'connectionSessionId'), false);
});

test('rapid polls reuse the exact layout they requested and refresh after a legend change', async t => {
  const initial={...snapshot(1),layoutRevision:'original',scenesRevision:'saved',scenes:[]};
  const f=await fixture(initial), ui=f.mount(); t.after(()=>ui.unmount());
  await turn();
  const first=ui.render().layout;
  let url;
  f.fetchState=value=>{url=value; return {...initial,layout:undefined,scenes:undefined};};
  await f.poll();
  assert.match(url,/layoutRevision=original/);
  assert.strictEqual(ui.render().state.layout,initial.layout);
  assert.strictEqual(ui.tree.layout,first);
  f.fetchState=()=>({...initial,layoutRevision:'updated',layout:[{code:'F1',label:'New',index:0}]});
  await f.poll();
  assert.equal(ui.render().layout[0].label,'New');
  f.fetchState=value=>value.includes('?')?{...initial,layoutRevision:'mismatch',layout:undefined}:initial;
  await f.poll();
  assert.deepEqual(ui.render().layout,initial.layout);
});

test('overlapping animation polls retain only works for the revision that supplied them', async t => {
  const original=[{id:'draft',name:'First take'}], renamed=[{id:'draft',name:'Second take'}];
  const f=await fixture({...snapshot(1),scenesRevision:'first',scenes:original});
  const ui=f.mount();t.after(()=>ui.unmount());
  await turn();
  f.fetchState=url=>{
    assert.equal(url,'/api/state?scenesRevision=first');
    return {...snapshot(2),scenesRevision:'first'};
  };
  await f.poll();
  assert.strictEqual(ui.render().state.scenes,original);
  const revisionBeforeSave=deferred();
  f.fetchState=()=>revisionBeforeSave.promise;
  const slow=ui.tree.refresh();
  await turn();
  f.fetchState=()=>({...snapshot(3),scenesRevision:'renamed',scenes:renamed});
  await ui.tree.refresh();
  revisionBeforeSave.resolve({...snapshot(2),scenesRevision:'first'});
  await slow;
  assert.strictEqual(ui.render().state.scenes,renamed);
  f.fetchState=url=>{
    assert.equal(url,'/api/state?scenesRevision=renamed');
    return {...snapshot(4),scenesRevision:'empty',scenes:[]};
  };
  await f.poll();
  assert.equal(ui.render().state.scenes.length,0);
});

test('Studio clears the read-only warning and continues polling while a native hotkey reply is pending', async t => {
  const f = await fixture(snapshot(1, {ready: false}));
  const delayed = deferred();
  f.reply = () => delayed.promise;
  const ui = f.mount(); t.after(() => ui.unmount());
  const display = () => deriveConnectionDisplay({state: ui.render().state});
  await turn();
  assert.equal(display().workTitle.zh, '已识别 · 灯光暂不可用');
  f.state = snapshot(2, {mode: 'trigger', enabled: false});
  await f.poll();
  assert.equal(display().stateId, 'usbReady');
  assert.equal(display().workTitle, null);
  assert.equal(display().capability.kind, 'perKey');
  assert.equal(await ui.tree.command({op: 'fixture'}), 'done');
  assert.equal(f.env.timers.size, 1);
  assert.equal(f.messages.length, 1);
  delayed.resolve(true);
  await turn();
  assert.deepEqual(f.messages.map(m => m.value.enabled), [true, false]);
});

test('sends the latest disable as soon as the prior call finishes, with at most one outstanding reply', async t => {
  const f = await fixture(snapshot(1));
  const acks = [];
  f.reply = () => {const ack = deferred(); acks.push(ack); return ack.promise;};
  const ui = f.mount(); t.after(() => ui.unmount());
  await turn();
  for (let revision = 2; revision <= 80; revision++) {
    f.state = snapshot(revision);
    await f.poll();
  }
  f.state = snapshot(81, {enabled: false});
  await ui.tree.refresh();
  assert.equal(acks.length, 1);
  acks[0].resolve(true);
  await turn();
  assert.deepEqual(f.messages.map(m => [m.value.revision, m.value.enabled]), [[1, true], [81, false]]);
  acks[1].resolve(true);
  await turn();
  f.state.codex.keys.lastEvent = {id: 20};
  await f.poll();
  assert.equal(acks.length, 2, 'diagnostics alone do not resubmit known native bindings');
  f.state.codex.keys.bindings[0].keyCode = 109;
  await f.poll();
  assert.equal(acks.length, 3, 'a changed binding must be sent, even if the revision was retained');
  acks[2].resolve(true);
});

test('retries an unavailable, rejected or unconfirmed native configuration on a fresh snapshot', async t => {
  const f = await fixture(snapshot(1));
  delete f.env.window.webkit;
  const ui = f.mount(); t.after(() => ui.unmount());
  await turn();
  assert.deepEqual(f.messages, []);
  f.env.window.webkit = {messageHandlers: {codexKeys: f.bridge}};
  f.reply = () => Promise.reject(new Error('host unavailable'));
  await f.poll();
  await turn();
  f.reply = () => false;
  await f.poll();
  await turn();
  f.reply = () => true;
  await f.poll();
  await turn();
  await f.poll();
  assert.equal(f.messages.length, 3);
  assert.equal(ui.render().serviceError, '');
});

test('only the newest completed request updates the UI and native configuration, including a service failure', async t => {
  const f = await fixture(snapshot(1));
  const ui = f.mount(); t.after(() => ui.unmount());
  await turn();
  const old = deferred(), newer = deferred();
  f.fetchState = () => old.promise;
  const a = ui.tree.refresh();
  await turn();
  f.fetchState = () => newer.promise;
  const b = ui.tree.refresh();
  await turn();
  newer.reject(new Error('service unavailable')); await b;
  old.resolve(snapshot(2, {ready: false})); await a;
  assert.equal(ui.render().state.device.protocolReady, true);
  assert.equal(ui.tree.serviceError, 'service unavailable');
  assert.equal(f.messages.at(-1).value, null);
  f.fetchState = () => snapshot(3);
  await ui.tree.refresh();
  assert.equal(ui.render().serviceError, '');
  assert.equal(f.messages.at(-1).value.revision, 3);
  const oldFailure = deferred();
  f.fetchState = () => oldFailure.promise;
  const c = ui.tree.refresh();
  await turn();
  f.fetchState = () => snapshot(4);
  await ui.tree.refresh();
  oldFailure.reject(new Error('superseded')); await c;
  assert.equal(ui.render().serviceError, '');
  assert.equal(f.messages.at(-1).value.revision, 4);
});

test('StrictMode cleanup fences late HTTP replies, timers and stale keyboard bindings', async t => {
  const f = await fixture(snapshot(1), {strict: true});
  const first = deferred(), second = deferred();
  const requests = [first, second];
  f.fetchState = () => requests.shift().promise;
  const ui = f.mount(); t.after(() => ui.unmount());
  await turn();
  f.strictReplay();
  await turn();
  first.resolve(snapshot(1)); await turn();
  assert.equal(ui.render().state, null);
  assert.deepEqual(f.messages, []);
  assert.equal(f.env.timers.size, 0);
  second.resolve(snapshot(2, {enabled: false})); await turn();
  assert.equal(ui.render().state.codex.keys.revision, 2);
  assert.equal(f.messages.length, 1);
  assert.equal(f.env.timers.size, 1);
});

test('shutdown discards queued bindings, restarts fresh on cancellation, and prevents work after unmount', async t => {
  const f = await fixture(snapshot(1));
  const ack = deferred();
  f.reply = () => ack.promise;
  const ui = f.mount(); await turn();
  f.state = snapshot(2);
  await f.poll();
  const setExiting = value => {
    f.env.window.__AIR_EXITING__ = value;
    f.env.window.dispatchEvent({type: 'nuphylab:shutdown'});
    ui.render();
  };
  setExiting(true);
  assert.equal(f.env.timers.size, 0);
  f.state = snapshot(3, {enabled: false});
  setExiting(false);
  await turn();
  assert.equal(ui.render().state.codex.keys.revision, 3);
  assert.equal(f.messages.length, 1);
  f.reply = () => true;
  ack.resolve(true); await turn();
  assert.deepEqual(f.messages.map(m => m.value.revision), [1, 3]);
  const late = deferred();
  f.fetchState = () => late.promise;
  const pending = f.poll(); await turn();
  ui.unmount();
  late.resolve(snapshot(4)); await pending;
  assert.equal(f.messages.length, 2);
  assert.equal(f.env.timers.size, 0);
  f.fetchState = () => snapshot(5);
  const replacement = f.mount(); t.after(() => replacement.unmount());
  await turn();
  assert.equal(replacement.render().state.codex.keys.revision, 5);
  assert.equal(f.messages.length, 3);
});
