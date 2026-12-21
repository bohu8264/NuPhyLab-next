import test from 'node:test';
import assert from 'node:assert/strict';
import {getLayoutForModel} from '../shared/layout.mjs';
import {sideIdleFrame} from '../server/agent-side-idle.mjs';
import {fakeService,until} from './helpers/fake-service.mjs';

const layout = getLayoutForModel('air75-v3');
const positions = new Map(layout.map(key => [key.code,key.index]));
const fRow = Array.from({length:6},(_,i) => positions.get('F'+(i+1)));
const black = '#000000';
const original = Array.from({length:84},(_,i) => ['#8855a4','#4bc731','#00cdff','#f94f40'][i%4]);
const aggregate = {status:'running',complete:true,fresh:true,count:2,succeeded:0};
const originalLightingState = [21,73,2,0,1,0,100,120,150,2,44,2,0,0,19,51,68];
const tasks = [{id:'a',title:'One',status:'running'},{id:'b',title:'Two',status:'completed'}];

async function fixture(t,config={}) {
  const service = await fakeService(t,{sideWholeZone:true,originalColors:original,originalLightingState,
    outputIdentity:{protocolReady:true,transport:'USB'},recordVisibleWrites:true,aggregate,tasks,...config});
  const send = async (op, body={}) => {
    const reply = await service.command({op,...body});
    assert.equal(reply.ok,true,JSON.stringify(reply));
    return reply.result;
  };
  await send('settings',{settings:{codexLightZone:'side',brightness:100,codexBrightness:100,codexAmbient:false,
    codexSelectedPulse:false,lightDurationMs:0,lightIdleMs:0,quotaSideEnabled:false}});
  return {...service,send,read:async() => (await send('readColors')).colors.slice(0,84),
    mode:enabled => send('agentMode',{source:'codex',enabled})};
}

for (const scale of [200,255]) test('idle side status blanks only six physical function keys and returns the original palette, scale '+scale,async t => {
  const s = await fixture(t,{customColorScale:scale});
  const before = await s.read();
  await s.mode(true);
  const idle = await until(s.state,v => v.playback.mode==='idle' && v.codex.lighting.side.ownsOutput,'side status did not settle');
  assert.equal(idle.codex.lighting.ownsOutput,false);
  assert.deepEqual(await s.read(),before.map((c,i)=> fRow.includes(i) ? black : c));
  const mark = (await s.operations()).length;
  await s.configure({aggregate:{...aggregate,status:'completed',succeeded:2}});
  await until(s.state,v => v.codex.lighting.side.color==='#6f9e85','status did not change');
  assert.ok(!(await s.operations()).slice(mark).some(op=>['arm','paint','restore'].includes(op.op)));
  await s.mode(false);
  assert.deepEqual(await s.read(),before);
  const end = await s.state();assert.equal(end.device.armed,false);
  assert.deepEqual(end.device.state,originalLightingState);
});

test('an already dark F row in a custom background requires only a side-light lease',async t=>{
  const background = original.map((c,i) => fRow.includes(i) ? black : c);
  const s = await fixture(t,{originalColors:background});
  const mark = (await s.operations()).length;
  await s.mode(true);await until(s.state,v=>v.codex.lighting.side.ownsOutput,'side output absent');
  assert.deepEqual(await s.read(),background);
  assert.ok(!(await s.operations()).slice(mark).some(op=>op.op==='arm'||op.op==='paint'));
  await s.mode(false);
});

test('side and backlight priority can be changed during the same triggered work, then stopped independently',async t=>{
  const s=await fixture(t);
  const art=Array(84).fill('#335511');art[fRow[2]]='#cf2211';
  await s.mode(true);await s.send('preview',{colors:art});
  await until(s.state,v=>v.codex.lighting.side.ownsOutput,'side lost at preview');
  assert.deepEqual(await s.read(),art);
  await s.send('triggerArm',{colors:art,trigger:{code:'Space',count:3,intervalMs:600}});
  const monitor=(await s.state()).trigger.monitor;
  await s.send('triggerFire');await until(s.state,v=>v.colors[fRow[2]]===art[fRow[2]],'trigger never lit its F3');
  let v=await s.state();assert.equal(v.codex.lighting.side.ownsOutput,true);
  await s.send('settings',{settings:{codexLightZone:'backlight'}});
  v=await until(s.state,v=>v.trigger.armed && v.codex.lighting.ownsOutput,'AI displaced the trigger');
  assert.equal(v.playback.mode,'trigger');assert.equal(v.trigger.monitor,monitor);
  const shown=await s.read();assert.equal(shown[fRow[0]],'#304ffe');assert.equal(shown[fRow[1]],'#00ff4c');
  await s.send('triggerFire');await until(s.state,v=>v.colors[positions.get('KeyJ')]===art[positions.get('KeyJ')],'trigger lost non-task keys');
  await s.send('settings',{settings:{codexLightZone:'side'}});
  await until(s.state,v=>v.trigger.armed && v.codex.lighting.side.ownsOutput && !v.codex.lighting.ownsOutput,'side did not reclaim only its LEDs');
  await s.mode(false);
  assert.equal((await s.state()).trigger.monitor,monitor);
  await s.mode(true);await s.send('triggerStop');
  await until(s.state,v=>v.playback.mode==='idle' && v.codex.lighting.side.ownsOutput,'idle did not resume');
  assert.deepEqual(await s.read(),original.map((c,i)=>fRow.includes(i)?black:c));
  await s.mode(false);assert.deepEqual(await s.read(),original);
});

for(const [modelId,count] of [['air75-v3',84],['air75-v3-jis',88]]) {
  test(modelId+' side idle preserves every non-task LED, including the actual module slot',()=>{
    const keys=getLayoutForModel(modelId);
    const taskLEDs=new Set(keys.filter(key=>/^F[1-6]$/.test(key.code)).map(key=>key.index));
    const visible=Array(count).fill('#425268');
    const frame=sideIdleFrame({colors:visible,customColorScale:200},keys,count);
    for(let i=0;i<count;i++){
      const channels=[1,3,5].map(start=>{
        const full=Math.floor(parseInt(frame[i].slice(start,start+2),16)*200/255);
        return i===count-1&&start>1?Math.floor(full*150/255):full;
      });
      assert.deepEqual(channels,taskLEDs.has(i)?[0,0,0]:[66,82,104],'logical LED '+i);
    }
  });
}

test('invalid or incomplete hardware readings never produce a partial standby mask',()=>{
  assert.throws(()=>sideIdleFrame({colors:original.slice(0,30)},layout,84));
  assert.throws(()=>sideIdleFrame({colors:original},layout.filter(k=>k.code!=='F3'),84));
  assert.throws(()=>sideIdleFrame({colors:[undefined,...original.slice(1)]},layout,84));
  const custom=original.map((c,i)=>fRow.includes(i)?black:c);
  assert.equal(sideIdleFrame({colors:custom},layout,84),null);
  assert.deepEqual(sideIdleFrame({colors:custom},layout,84,true),custom);
});

test('game stop consults the current assistant mode after it was changed in a game',async t=>{
  const s=await fixture(t);
  await s.addFeature('game');
  await s.send('settings',{settings:{codexLightZone:'backlight'}});
  for(const originallyOn of [false,true]){
    await s.mode(originallyOn);await s.send('gameStart',{gameType:'snake'});
    await s.mode(!originallyOn);
    let v=await s.state();assert.equal(v.playback.mode,'game');assert.equal(v.game.status,'running');
    await s.send('gameStop');v=await s.state();
    assert.equal(v.settings.codexEnabled,!originallyOn);
    assert.equal(v.playback.mode,originallyOn?'idle':'agent');
    assert.equal(v.codex.lighting.ownsOutput,!originallyOn);
  }
});

test('side status survives the existing audio capture and its completion color can change while listening',async t=>{
  const s=await fixture(t);await s.mode(true);
  await s.send('audioInventory',{systemSupported:true,devices:[],microphonePermission:true});
  await s.send('audioStart');
  const v=await until(s.state,v=>v.playback.mode==='audio' && v.codex.lighting.side.ownsOutput,'audio displaced the side LEDs');
  const id=v.audio.session;
  assert.equal((await s.send('audioPacket',{session:id,status:'listening',rms:1,bands:Array(8).fill(1)})).accepted,true);
  await s.configure({aggregate:{...aggregate,status:'completed',succeeded:2}});
  await until(s.state,t=>t.codex.lighting.side.color==='#6f9e85','audio hid the new task status');
  await s.send('settings',{settings:{codexLightZone:'backlight'}});
  const back=await until(s.state,v=>v.codex.lighting.ownsOutput && v.audio.session===id,'audio capture restarted');
  assert.equal(back.colors[fRow[0]],'#304ffe');
  await s.mode(false);assert.equal((await s.state()).audio.session,id);
});

test('live air painting uses its own background and retains active task LEDs through the last stroke',async t=>{
  const s=await fixture(t,{firmwareVersion:'2.0.0.7',latestFirmware:'2.0.0.7',firmwareOffline:true});
  await s.send('settings',{settings:{codexLightZone:'backlight'}});await s.mode(true);
  const art=Array(84).fill('#115566');await s.send('preview',{colors:art});
  const d=(await s.state()).device;
  const lease={id:'light-buddy',modelId:d.modelId,connectionSessionId:d.connectionSessionId};
  assert.equal((await s.send('airPaintLive',{...lease,action:'begin',requestedAt:Date.now()})).active,true);
  const stroke=Array(84).fill('#031425');
  await s.send('airPaintLive',{...lease,action:'frame',colors:stroke});
  let sampled=await s.read();assert.equal(sampled[fRow[0]],'#304ffe');assert.equal(sampled[positions.get('KeyJ')],stroke[0]);
  await s.send('airPaintLive',{...lease,action:'end'});
  sampled=await s.read();assert.equal(sampled[fRow[0]],'#304ffe');assert.equal(sampled[positions.get('KeyJ')],art[0]);
});

test('replacing a side-only idle mask with an animation, and turning the assistant off, preserves the playing work',async t=>{
  const s=await fixture(t);await s.mode(true);
  await s.send('play',{colors:original,animation:{effect:'pulse',speed:4,loop:true}});
  await until(s.state,v=>v.playback.mode==='animation' && v.codex.lighting.side.ownsOutput,'animation displaced side status');
  const mark=(await s.operations()).length;
  await s.mode(false);const start=await s.state();
  await until(s.state,v=>v.playback.mode==='animation' && v.playback.framesSent>start.playback.framesSent+2,'animation stopped');
  assert.ok(!(await s.operations()).slice(mark).some(o=>o.op==='restore'));
  await s.send('stop');assert.deepEqual(await s.read(),original);
});

test('side status survives an unsupported key color read and retries the mask after a valid sample',async t=>{
  const s=await fixture(t,{customColorScale:99});
  await s.mode(true);
  const side=await until(s.state,v=>v.codex.lighting.side.ownsOutput,'side output waited for unavailable key colors');
  assert.equal(side.device.armed,false);
  await s.configure({customColorScale:255});
  await until(s.state,v=>v.device.armed && v.codex.lighting.side.ownsOutput,'valid key colors did not resume the mask',6500);
  assert.deepEqual(await s.read(),original.map((c,i)=>fRow.includes(i)?black:c));
  await s.mode(false);assert.deepEqual(await s.read(),original);
});
