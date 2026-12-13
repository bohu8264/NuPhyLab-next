import test from 'node:test';
import assert from 'node:assert/strict';
import {fakeService} from './helpers/fake-service.mjs';

test('native background controls keep their settings without fetching artwork and play the current saved work', async t => {
  const service = await fakeService(t, {freshLibrary:true, tasks:[{id:'fixture', status:'running', title:'Private title'}]});
  const url = new URL('/api/host-state', service.url);
  assert.equal((await fetch(url)).status, 403);
  const host = async () => (await fetch(url, {headers:{'X-Air-Token':service.token}})).json();
  const command = async body => {
    const result = await service.command(body);
    assert.equal(result.ok, true, result.error);
    return result.result;
  };
  const full = await service.state();
  const first = await host();
  for (const [key,value] of Object.entries(first.codex.keys)) assert.deepEqual(value, full.codex.keys[key]);
  assert.deepEqual(first.native, full.native);
  assert.deepEqual(first.audio.capture, full.audio.capture);
  assert.deepEqual(first.settings.sidebarFeatures, full.settings.sidebarFeatures);
  assert.equal(first.settings.language, full.settings.language);
  assert.equal(first.codex.adaptation.status, full.codex.adaptation.status);
  assert.equal(first.codex.tasks, undefined);
  const colors = Array(84).fill('#dc1210');
  const {savedScene} = await command({op:'saveScene', scene:{name:'Test light',colors,animation:{effect:'static'}}});
  assert.deepEqual((await host()).scenes, []);
  await service.addFeature('control-deck');
  const deck = await host();
  assert.deepEqual(deck.scenes, [{id:savedScene.id,name:'Test light'}]);
  assert.deepEqual(deck.codex.tasks, [{id:'fixture',status:'running'}]);
  const play = {op:'play', deckSceneId:savedScene.id, connectionSessionId:deck.device.connectionSessionId};
  const edited = colors.map(() => '#1848b0');
  await command({op:'settings',settings:{brightness:100}});
  await command({op:'saveScene',scene:{...savedScene,name:'Edited',colors:edited}});
  assert.deepEqual((await host()).scenes,[{id:savedScene.id,name:'Edited'}]);
  assert.equal((await service.command({...play,connectionSessionId:'previous-device'})).ok,false);
  await command(play);
  assert.deepEqual((await service.state()).colors, edited);
  await command({op:'audioInventory',systemSupported:true,devices:[{id:'mic',name:'Fixture'}],microphonePermission:true});
  await command({op:'audioStart'});
  assert.equal((await host()).audio.capture.enabled, true);
  assert.deepEqual((await host()).audio.capture, (await service.state()).audio.capture);
  await command({op:'audioStop'});
  assert.equal((await host()).audio.capture.enabled, false);
  await command({op:'deleteScene',id:savedScene.id});
  assert.deepEqual((await host()).scenes, []);
  const before = (await service.state()).playback.mode;
  assert.equal((await service.command(play)).ok,false);
  assert.equal((await service.state()).playback.mode,before);
});

test('a queued action for another keyboard cannot interrupt the current output',async t=>{
  const service=await fakeService(t,{firmwareOffline:true});
  const current=(await service.state()).device.connectionSessionId;
  assert.ok(current);
  const colors=Array(84).fill('#123456');
  assert.equal((await service.command({op:'preview',colors,connectionSessionId:current})).ok,true);
  const before=await service.state();
  assert.ok(before.colors.some(color=>color!=='#000000'));
  for(const op of ['stop','pause','triggerStop','triggerArm','nativeLighting','restore','audioStart','audioStop','gameInput','play','preview']){
    const reply=await service.command({op,colors,connectionSessionId:'old-board'});
    assert.equal(reply.ok,false,op);
    assert.match(reply.error,/键盘连接已更改/,op);
  }
  const after=await service.state();
  assert.equal(after.playback.mode,'static');
  assert.deepEqual(after.colors,before.colors);
});

test('state polls omit unchanged animation frames and resend works after each library edit',async t=>{
  const service=await fakeService(t,{skipInitialConnect:true});
  const read=async revision=>{
    const url=new URL('/api/state',service.url);
    if(revision)url.searchParams.set('scenesRevision',revision);
    const response=await fetch(url,{headers:{'X-Air-Token':service.token}});
    assert.equal(response.status,200);
    return response.json();
  };
  const before=await read();
  assert.deepEqual(before.scenes,[]);
  const colors=Array(84).fill('#ab126f');
  const animation={effect:'frames',speed:4,direction:'right',loop:true,
    frames:Array.from({length:90},()=>({colors,duration:80}))};
  const save=async body=>{const reply=await service.command(body);assert.equal(reply.ok,true,JSON.stringify(reply));return reply.result;};
  const {savedScene}=await save({op:'saveScene',scene:{name:'First take',colors,animation}});
  const full=await read(before.scenesRevision);
  assert.equal(full.scenes[0].animation.frames.length,90);
  assert.notEqual(full.scenesRevision,before.scenesRevision);
  const delta=await read(full.scenesRevision);
  assert.equal(delta.scenesRevision,full.scenesRevision);
  assert.equal(Object.hasOwn(delta,'scenes'),false);
  assert.ok(delta.device && delta.trigger && delta.previewColors);
  assert.deepEqual((await read()).scenes,full.scenes);
  await save({op:'saveScene',scene:{...savedScene,name:'Second take'}});
  const renamed=await read(full.scenesRevision);
  assert.equal(renamed.scenes[0].name,'Second take');
  await save({op:'deleteScene',id:savedScene.id});
  assert.deepEqual((await read(renamed.scenesRevision)).scenes,[]);
});
