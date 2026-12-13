import test from 'node:test';
import assert from 'node:assert/strict';
import {getKeyboardProfile, canvasCountForLayout} from '../shared/keyboard-models.mjs';
import {getLayoutForModel} from '../shared/layout.mjs';
import {createTypingEffect, keyLightInputs} from '../shared/trigger.mjs';
import {FirmwareChecker} from '../server/firmware.mjs';

const profiles = [
  {id:'air75-v3-iso', pid:0x102a, slots:85, firmware:'2.0.2.8',
    keys:{F4:4, Backquote:15, Enter:43, ShiftLeft:59, IntlBackslash:60, ArrowRight:83}},
  {id:'air75-v3-jis', pid:0x1029, slots:88, firmware:'2.0.0.7',
    keys:{F4:4, IntlYen:28, Enter:44, IntlRo:71, NonConvert:78, Space:79, Convert:80, KanaMode:81, ArrowRight:86}},
];

for (const {id,pid,slots,firmware,keys} of profiles) {
  test(id + ' uses physical positions and keeps the top module dark', () => {
    const profile = getKeyboardProfile(id);
    const layout = getLayoutForModel(id);
    assert.deepEqual(profile.productIds,[pid]);
    assert.equal(profile.sideCount,20);
    assert.equal(profile.keyCount,slots);
    assert.equal(layout.length,slots-1);
    assert.deepEqual(profile.unmappedIndices,[slots-1]);
    assert.equal(canvasCountForLayout(layout.slice(0,2)),slots);
    const bloom = createTypingEffect(layout,'aurora-bloom');
    for (const [code,index] of Object.entries(keys)) {
      assert.equal(layout.find(key => key.code === code)?.index,index,code);
      assert.ok(keyLightInputs.some(key => key.code === code),code);
      bloom.clear();
      assert.ok(bloom.fire(code,0));
      const frame = bloom.render(16);
      assert.equal(frame.length,slots);
      assert.deepEqual(frame.flatMap((c,i) => c === '#000000' ? [] : [i]),[index],code);
    }
    assert.equal(layout.find(key => key.code === 'Enter').h,2);
  });
  test(id + ' compares its own firmware feed and never recommends a downgrade', async () => {
    const p = getKeyboardProfile(id);
    const candidate = {code:200,data:{businessId:p.businessId,type:'1',environment:'prod',status:'0',versionNumber:'2.0.0.7'}};
    const checker = new FirmwareChecker({fetchImpl:async()=>Response.json(candidate)});
    checker.setModel(id);
    await checker.refresh();
    const result = checker.snapshot({connected:true,transport:'USB',protocolReady:true,modelId:id,capabilities:{perKey:true},firmwareVersion:firmware});
    assert.equal(result.status,firmware === '2.0.0.7' ? 'current' : 'newer');
    assert.equal(result.compatible,true);
    assert.equal(result.upgradeRecommended,false);
  });
}

import {setLayoutModel} from '../shared/layout.mjs';
import {describeLightingLayout} from '../shared/lighting-recipe.mjs';
import {KeycapPreferences} from '../server/keycap-preferences.mjs';
import {mkdtemp,rm} from 'node:fs/promises';
import path from 'node:path';
import os from 'node:os';
import {fakeService} from './helpers/fake-service.mjs';

test('ISO legends are physical positions on all three regional layouts and both firmware profiles', () => {
  const iso='air75-v3-iso', original=setLayoutModel(iso);
  try {
    for(const [region,legends] of Object.entries({
      de:{KeyY:'Z',KeyZ:'Y',Semicolon:'Ö',Quote:'Ä',BracketLeft:'Ü',IntlBackslash:'<'},
      fr:{KeyQ:'A',KeyW:'Z',KeyA:'Q',KeyZ:'W',Semicolon:'M',KeyM:','},
      uk:{KeyY:'Y',KeyZ:'Z',Digit3:'3 £'},
    })) for(const mode of [0,1]) {
      const layout=setLayoutModel(iso,region,mode);
      assert.strictEqual(setLayoutModel(iso,region,mode),layout);
      assert.deepEqual(layout.map(({label,...key})=>key),original.map(({label,...key})=>key));
      const ai=describeLightingLayout(iso);
      const bloom=createTypingEffect(layout,'aurora-bloom');
      for(const [code,label] of Object.entries(legends)) {
        const key=layout.find(k=>k.code===code);assert.equal(key.label,label);assert.equal(ai.keycapLegends[code],label);
        bloom.clear();bloom.fire(code,0);
        assert.deepEqual(bloom.render(16).flatMap((c,i)=>c==='#000000'?[]:[i]),[key.index]);
      }
    }
    assert.equal(setLayoutModel('air75-v3-jis').find(k=>k.code==='IntlYen').label,'¥');
    assert.equal(setLayoutModel('air75-v3').find(k=>k.code==='KeyZ').label,'Z');
  } finally {setLayoutModel('air75-v3');}
});

test('same-PID ISO keyboards remember independent choices, honor the HID country, and handle anonymous sessions', async t=>{
  const dir=await mkdtemp(path.join(os.tmpdir(),'nuphy-keycap-test-'));
  t.after(()=>rm(dir,{recursive:true,force:true}));
  const de={connected:true,modelId:'air75-v3-iso',keycapDeviceId:'a'.repeat(64),hidCountryCode:0,connectionSessionId:'one'};
  const fr={...de,keycapDeviceId:'b'.repeat(64),connectionSessionId:'two',hidCountryCode:8};
  let prefs=await new KeycapPreferences(dir).load();
  assert.deepEqual(prefs.describe(de),{region:null,source:'unknown'});
  for(const [country,region] of [[8,'fr'],[9,'de'],[32,'uk'],[0,null],[33,null],[1,null]])
    assert.equal(prefs.describe({...de,hidCountryCode:country}).region,region);
  await prefs.choose(de,'one','de');await prefs.choose(fr,'two','uk');
  prefs=await new KeycapPreferences(dir).load();
  assert.equal(prefs.describe({...de,connectionSessionId:'three'}).region,'de');
  assert.equal(prefs.describe(fr).region,'uk');
  await prefs.choose(fr,'two','auto');assert.equal(prefs.describe(fr).source,'usb');
  const anon={...de,keycapDeviceId:null,connectionSessionId:'four'};
  await prefs.choose(anon,'four','fr');assert.equal(prefs.describe(anon).source,'session');
  assert.equal(prefs.describe({...anon,connectionSessionId:'five'}).region,null);
  assert.equal(prefs.describe({connected:false}),null);
  await assert.rejects(prefs.choose(de,'stale','fr'));
  await assert.rejects(prefs.choose(de,'one','ja'));
  await assert.rejects(prefs.choose({...fr,modelId:'air75-v3'},'two','de'));
});

test('real service updates the ISO canvas and suppresses side writes during key-triggered output',async t=>{
  const service=await fakeService(t,{freshLibrary:true,modelId:'air75-v3-iso',latestFirmware:'2.0.0.7',firmwareVersion:'2.0.2.8',
    readProbeVerified:true,sideWholeZone:true,connectionWake:true,skipInitialConnect:true,recordVisibleWrites:true,
    outputIdentity:{transport:'USB',vendorId:0x19f5,productId:0x102a,keycapDeviceId:'c'.repeat(64),hidCountryCode:0,
      keyLedCount:85,ledCount:105,protocolReady:true},storedSettings:{autoConnect:false,sidebarFeatures:['studio','library','codex'],quotaSideEnabled:true}});
  assert.equal((await service.command({op:'connect'})).ok,true);
  const initial=await service.state(),session=initial.device.connectionSessionId;
  assert.equal(initial.device.capabilities.sideWholeZone,false);
  assert.equal((await service.operations()).some(e=>e.op==='armConnectionWake'),true);
  assert.equal(initial.device.keycaps.region,null);
  const poll=async revision=>{
    const url=new URL('/api/state',service.url);
    url.searchParams.set('layoutRevision',revision);
    return (await fetch(url,{headers:{'X-Air-Token':service.token}})).json();
  };
  assert.ok(initial.layoutRevision);
  assert.equal(Object.hasOwn(await poll(initial.layoutRevision),'layout'),false);
  assert.equal((await service.command({op:'setKeycapRegion',connectionSessionId:session,region:'de'})).ok,true);
  const next=await poll(initial.layoutRevision);
  assert.notEqual(next.layoutRevision,initial.layoutRevision);
  assert.equal(Object.hasOwn(await poll(next.layoutRevision),'layout'),false);
  assert.deepEqual(next.device.keycaps,{region:'de',source:'saved'});
  assert.equal(next.layout.find(k=>k.code==='KeyY').label,'Z');
  assert.deepEqual(next.scenes,initial.scenes);assert.deepEqual(next.settings,initial.settings);
  assert.equal((await service.command({op:'settings',settings:{codexLightZone:'side'}})).ok,false);
  const armed=await service.command({op:'triggerArm',connectionSessionId:session,colors:Array(85).fill('#251c27'),trigger:{effect:'aurora-bloom'}});
  assert.equal(armed.ok,true,JSON.stringify(armed));
  assert.equal((await service.state()).trigger.armed,true);
  assert.equal((await service.command({op:'stop'})).ok,true);
  assert.equal((await service.operations()).filter(e=>e.op==='side').length,0);
});
