import test from 'node:test';
import assert from 'node:assert/strict';
import {fakeService,until} from './helpers/fake-service.mjs';
import {airPaintCanvas,airPaintFrame} from '../shared/air-paint.mjs';

async function setup(t, connected=true) {
  const svc=await fakeService(t,{freshLibrary:true,present:connected,skipInitialConnect:!connected,
    outputIdentity:{transport:'USB',protocolReady:connected},firmwareVersion:'2.0.0.7',latestFirmware:'2.0.0.7',
    firmwareOffline:true,recordVisibleWrites:true,storedSettings:{sidebarFeatures:['studio','library'],brightness:100,lightIdleMs:0,lightDurationMs:0}});
  const before=await svc.state(), modelId=before.device.layoutModelId;
  const canvas=airPaintCanvas(modelId);
  const frame=airPaintFrame(canvas,[{x:0.3,y:0.48,t:0,lift:true}],80,'#ff2800','comet');
  const options={op:'airPaintLive',id:'stroke-a',connectionSessionId:before.device.connectionSessionId,modelId};
  async function command(req){const r=await svc.command(req);assert.equal(r.ok,true,r.error);return r.result;}
  const live=(action,extra={})=>command({...options,action,...(action==='begin'?{requestedAt:Date.now()}:{}),...extra});
  return {svc,command,live,frame,canvas};
}

test('Live air painting shares preview pixels, fades to black and returns the exact preceding artwork',async t=>{
  const {svc,command,live,frame,canvas}=await setup(t);
  const original=canvas.off.map(()=>'#006280');
  await command({op:'preview',colors:original});
  assert.equal((await live('begin')).active,true);
  assert.deepEqual((await svc.state()).previewColors,canvas.off);
  assert.equal((await live('frame',{colors:frame})).active,true);
  assert.deepEqual((await svc.state()).previewColors,frame);
  assert.equal((await live('begin',{id:'other'})).active,false);
  await live('end',{id:'other'});
  assert.deepEqual((await svc.state()).previewColors,frame);
  await live('frame',{colors:canvas.off});
  assert.deepEqual((await svc.state()).previewColors,canvas.off);
  await live('end');
  assert.deepEqual((await svc.state()).previewColors,original);
  assert.equal((await live('frame',{colors:frame})).active,false);
  assert.equal((await svc.command({op:'libraryLightControl',action:'next'})).ok,false);
});

test('Switching scenes and locking or losing a drawing page invalidates its USB lease',async t=>{
  const {svc,command,live,frame,canvas}=await setup(t);
  await command({op:'stop'});
  assert.equal((await live('begin')).active,true);
  await live('frame',{colors:frame});
  await until(svc.state,s=>!s.device.armed,'A vanished WebView must return the keyboard to firmware',5000);
  assert.equal((await live('frame',{colors:frame})).active,false);
  const other=canvas.off.map(()=>'#10005c');
  await live('begin',{id:'second'});
  await command({op:'preview',colors:other});
  assert.equal((await live('frame',{id:'second',colors:frame})).active,false);
  assert.deepEqual((await svc.state()).previewColors,other);
  await live('begin',{id:'third'});
  await command({op:'interruptAirPaint',before:1});
  assert.equal((await live('frame',{id:'third',colors:frame})).active,true);
  await command({op:'interruptAirPaint',before:Date.now()});
  assert.equal((await live('frame',{id:'third'})).active,false);
  assert.deepEqual((await svc.state()).previewColors,other);
  assert.equal((await live('begin',{id:'old-open',requestedAt:1})).active,false);
  await live('begin',{id:'fourth'});
  await command({op:'disconnect'});
  await command({op:'connect'});
  assert.equal((await live('frame',{id:'fourth',colors:frame})).active,false);
  assert.equal((await live('begin',{connectionSessionId:'old-session'})).active,false);
});

test('Offline air painting never acquires the hardware',async t=>{
  const {svc,live,frame}=await setup(t,false), before=await svc.operations();
  assert.equal((await live('begin')).active,false);
  assert.equal((await live('frame',{colors:frame})).active,false);
  assert.equal((await svc.operations()).slice(before.length).some(o=>o.operation==='paint'||o.op==='arm'),false);
});
