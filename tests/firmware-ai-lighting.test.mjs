import test from 'node:test';
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import {mkdir} from 'node:fs/promises';
import path from 'node:path';
import {KEYBOARD_MODELS} from '../shared/keyboard-models.mjs';
import {getLayoutForModel,getLayoutModel,setLayoutModel} from '../shared/layout.mjs';
import {codexBindings} from '../shared/codex-keys.mjs';
import {claudeBindings} from '../shared/claude-keys.mjs';
import {HOOK_MARKER} from '../server/claude-hooks.mjs';
import {firmwarePrompt} from '../shared/firmware-onboarding.mjs';
import {lightingUnavailableMessage} from '../shared/device-status.mjs';
import {agentLightZone} from '../shared/agent-cohort.mjs';
import {FIRMWARE_MODELS,FirmwareChecker,firmwareAPI} from '../server/firmware.mjs';
import {fakeService,until} from './helpers/fake-service.mjs';

// Independent snapshots of NuPhyIO production keyboard releases, 2026-12-19.
// Do not derive the old revisions from the shipping list: removing one must fail.
const history = {
  'air75-v3':['1.0.16.6','1.0.23.6','2.0.0.7','2.0.2.8'],
  'air75-v3-iso':['2.0.0.7','2.0.2.8'], 'air75-v3-jis':['2.0.0.7','2.0.2.8'],
  kick75:['4.0.18.6','5.0.3.8'],
  'node75-lp':['1.0.10.6','2.0.3.8'], 'node75-hp':['1.0.10.6'],
  'air65-v3':['1.0.5.6'], 'air100-v3':['1.0.6.6'],
  'node100-lp':['1.0.7.6'], 'node100-hp':['1.0.7.6'],
};
const scaled = new Set(['1.0.23.6','2.0.0.7','2.0.2.8','2.0.3.8','5.0.3.8']);
const permissions={inputMonitoring:true,accessibility:true,canPostEvents:true};
const running={id:'work',title:'Synthetic test',status:'running'};
const ok=async(s,body)=>{const r=await s.command(body);assert.equal(r.ok,true,JSON.stringify(r).slice(0,350));return r.result;};

// fakeService routes the hook, events and config to a disposable directory.
async function verifyClaude(s,index) {
  await mkdir(s.claudeDir,{recursive:true});
  await ok(s,{op:'claudeHookInstall'});
  await ok(s,{op:'agentMode',source:'claude',enabled:true});
  for(const [event,color] of [['SessionStart','#00ff4c'],['UserPromptSubmit','#304ffe'],
    ['PermissionRequest','#ff6d00'],['StopFailure','#ff0033']]){
    const child=spawn(path.join(s.claudeHookDir,HOOK_MARKER),[s.claudeSpool],{stdio:['pipe','ignore','ignore']});
    const closed=once(child,'close');
    child.stdin.end(JSON.stringify({hook_event_name:event,session_id:'fixture',cwd:s.claudeDir,tool_name:'Bash',error:'rate_limit'}));
    assert.equal((await closed)[0],0);
    await until(s.state,v=>v.claude.lighting.ownsOutput&&v.colors[index]===color,'Claude '+event);
    assert.equal((await ok(s,{op:'verifyColors'})).matches,true);
  }
  await ok(s,{op:'agentMode',source:'claude',enabled:false});
}

test('Air65 displays F1–F6 on the number row without assigning a digit shortcut or overlapping custom bindings',()=>{
  const before=getLayoutModel();
  try{
    setLayoutModel('air65-v3');
    for(const [source,bindings] of [['codex',codexBindings],['claude',claudeBindings]]){
      const row=bindings().slice(0,6);
      assert.deepEqual(row.map(b=>b.code),['F1','F2','F3','F4','F5','F6']);
      assert.deepEqual(row.map(b=>b.ledIndex),[1,2,3,4,5,6]);
      const custom=bindings({[source+'TaskKeys']:['F1','Digit1','KeyA','F4','F5','F6']});
      assert.equal(custom[0].ledIndex,null);
      assert.equal(custom[1].ledIndex,1);
      assert.equal(custom[2].ledIndex,getLayoutForModel('air65-v3').find(k=>k.code==='KeyA').index);
    }
  }finally{setLayoutModel(before);}
});

test('release coverage is model-specific and does not promote simulation to hardware testing',async()=>{
  assert.deepEqual(Object.keys(history).sort(),Object.keys(KEYBOARD_MODELS).sort());
  assert.equal(FIRMWARE_MODELS.kick75.verifiedVersion,'4.0.18.6');
  assert.equal(FIRMWARE_MODELS['node75-lp'].verifiedVersion,null);
  assert.equal(FIRMWARE_MODELS['air75-v3-jis'].verifiedVersion,null);
  for(const [modelId,versions] of Object.entries(history)){
    const model=FIRMWARE_MODELS[modelId];
    assert.deepEqual(model.qualifiedVersions,versions);
    assert.equal(model.minimumVersion,versions[0]);
    assert.equal(model.qualifiedVersion,versions.at(-1));
    const checker=new FirmwareChecker({fetchImpl:async url=>{
      assert.equal(url,firmwareAPI(modelId));
      return Response.json({code:200,data:{businessId:model.businessId,type:'1',environment:'prod',status:'0',versionNumber:versions.at(-1)}});
    }});
    checker.setModel(modelId);
    for(const online of [false,true]){
      if(online)await checker.refresh();
      for(const firmware of versions){
        const device={modelId,connected:true,firmware,protocolReady:true,capabilities:{perKey:true,readProbeVerified:true}};
        const fw=checker.snapshot(device);
        assert.equal(fw.compatible,true);
        assert.equal(fw.updateRequired,false);
        assert.equal(fw.upgradeRecommended,online && firmware!==versions.at(-1));
        assert.equal(firmwarePrompt({device,firmware:fw})?.required??false,false);
        assert.doesNotMatch(lightingUnavailableMessage({device,firmware:fw}),/更新键盘固件/);
        for(const patch of [{readOnly:true},{protocolReady:false},{capabilities:{perKey:true,readProbeVerified:false}}])
          assert.equal(checker.snapshot({...device,...patch}).compatible,false);
      }
    }
    checker.close();
  }
});

for(const [modelId,versions] of Object.entries(history)){
  const p=KEYBOARD_MODELS[modelId], layout=getLayoutForModel(modelId);
  const iso=modelId==='air75-v3-iso', side=modelId==='air75-v3'||modelId==='air75-v3-jis';
  for(const firmwareVersion of versions) for(const productId of p.productIds){
    test(modelId+' '+firmwareVersion+' USB '+productId.toString(16)+' AI transitions, readback, artwork, and release',async t=>{
      const service=await fakeService(t,{modelId,firmwareVersion,latestFirmware:versions.at(-1),freshLibrary:true,
        permissions,tasks:[running],customColorScale:scaled.has(firmwareVersion)?200:255,
        readProbeVerified:true,connectionWake:false,sideWholeZone:!iso,functionKeyAdaptation:p.functionRow,
        outputIdentity:{transport:'USB',vendorId:p.vendorId,productId,keyLedCount:p.keyCount,ledCount:p.keyCount+p.sideCount,protocolReady:true},
        storedSettings:{autoConnect:false,quotaSideEnabled:false,brightness:100,lightDurationMs:0,lightIdleMs:0,
          codexLightZone:iso?'side':'backlight',codexLightMode:'keys',claudeLightMode:'keys',claudeLightZone:'backlight',
          codexSelectedPulse:false,codexAmbient:false,claudeSelectedPulse:false,claudeAmbient:false}});
      const run=body=>ok(service,body);
      const mode=(enabled,source='codex')=>run({op:'agentMode',source,enabled});
      await run({op:'checkFirmware'});
      const initial=await until(service.state,v=>v.firmware.latestConfirmed,'firmware cache not ready');
      assert.equal(initial.firmware.current,firmwareVersion);
      assert.equal(initial.firmware.latest,versions.at(-1));
      assert.equal(initial.firmware.compatible,true);
      assert.equal(initial.firmware.updateRequired,false);
      assert.equal(initial.firmware.functionKeysReady,p.functionRow);
      const art=Array(p.canvasCount).fill('#234567');
      for(const i of p.unmappedIndices)art[i]='#000000';
      await run({op:'preview',colors:art});
      await mode(true);
      const index=layout.find(k=>k.code===(p.functionRow?'F1':'Digit1')).index;
      const runningState=await until(service.state,v=>v.colors[index]==='#304ffe','task not blue');
      assert.equal(runningState.codex.lighting.zone,'backlight');
      assert.equal(runningState.codex.lighting.ownsOutput,true);
      if(iso)assert.equal(runningState.settings.codexLightZone,'side');
      assert.equal(runningState.colors[20],art[20]);
      const read=await run({op:'verifyColors'});
      assert.equal(read.checked,p.keyCount);
      assert.deepEqual(read.mismatches,[]);
      assert.equal(read.matches,true);
      for(const [status,color] of [['needsInput','#ff6d00'],['error','#ff0033'],['completed','#00ff4c']]){
        await service.configure({tasks:[{...running,status}]});
        const frame=await until(service.state,v=>v.colors[index]===color,'wrong color for '+status);
        assert.equal(frame.colors[20],art[20]);
        assert.equal((await run({op:'verifyColors'})).matches,true);
      }
      await run({op:'settings',settings:{codexLightMode:'whole',codexWholeTaskId:running.id}});
      await until(service.state,v=>layout.every(key=>v.colors[key.index]==='#00ff4c'),'whole-board completion');
      assert.equal((await run({op:'verifyColors'})).matches,true);
      await mode(false);
      assert.deepEqual((await service.state()).colors,art);
      await run({op:'restore'});
      if(side){
        await run({op:'settings',settings:{codexLightZone:'side'}});
        const aggregate={status:'running',complete:true,fresh:true,count:1,succeeded:0};
        await service.configure({aggregate});await mode(true);
        await until(service.state,v=>v.codex.lighting.side.ownsOutput,'side indicator missing');
        await service.configure({aggregate:{...aggregate,status:'completed',succeeded:1}});
        await until(service.state,v=>v.device.sideColor==='#6f9e85','side completion missing');
        await mode(false);
        assert.ok((await service.operations()).some(op=>op.op==='side'&&op.restore));
      }
      await verifyClaude(service,index);
      if(iso)assert.equal((await service.operations()).some(e=>e.op==='side'),false);
      const final=await service.state();
      assert.equal(final.device.recoveryPending,false);
      assert.equal(final.device.armed,false);
    });
  }
}
test('switching to ISO keeps the saved side preference for both assistants',()=>{
  for(const source of ['codex','claude']){
    const settings=Object.freeze({[source+'LightZone']:'side'});
    for(const model of ['air75-v3','air75-v3-iso','air75-v3-jis'])
      assert.equal(agentLightZone(settings,source,model),model==='air75-v3-iso'?'backlight':'side');
  }
});
