import test from 'node:test';
import assert from 'node:assert/strict';
import {availableFirmwareUpdate} from '../shared/firmware-onboarding.mjs';
import {createVMEnvironment,walkAll,textOf,plain} from './helpers/source-ui-vm.mjs';
import {appDraftFixture} from './helpers/app-draft-fixture.mjs';

const old=()=>({settings:{language:'en'},device:{connected:true,armed:true,modelId:'air75-v3',firmware:'1.0.16.6'},firmware:{modelId:'air75-v3',modelName:'Air75 V3',current:'1.0.16.6',latest:'1.0.23.6',latestConfirmed:true,updateAvailable:true,status:'updateAvailable',stale:false}});
test('firmware notification requires a verified update for the actual current keyboard',()=>{
  assert.equal(availableFirmwareUpdate(old()).target,'1.0.23.6');
  for(const patch of [
    {firmware:{latestConfirmed:false}},{firmware:{updateAvailable:false}},{firmware:{status:'unavailable'}},{firmware:{stale:true}},
    {firmware:{modelId:'kick75'}},{firmware:{current:'unknown'}},{firmware:{latest:'1.0.16.6'}},
    {device:{connected:false}},{device:{modelId:'kick75'}},{device:{firmware:'1.0.23.6'}},
  ]){
    const state=old();for(const [key,value] of Object.entries(patch))Object.assign(state[key],value);
    assert.equal(availableFirmwareUpdate(state),null,JSON.stringify(patch));
  }
  const readOnly=old();Object.assign(readOnly.device,{connected:false,identified:true,firmwareDetectionAvailable:true,readOnly:true,capabilities:{perKey:false}});
  assert.ok(availableFirmwareUpdate(readOnly));assert.equal(readOnly.device.capabilities.perKey,false);
});

test('actual App settings dot opens Updates and clears after firmware changes or disconnect',async()=>{
  const f=await appDraftFixture({state:old()});
  const dots=()=>f.nodes().filter(node=>node.props?.className==='settings-update-dot');
  assert.equal(dots().length,1);assert.equal(dots()[0].props['aria-label'],'Keyboard firmware update available');
  await f.click('设置');assert.equal(f.child('Settings').props.initialTab,'updates');assert.equal(dots().length,1,'opening settings does not acknowledge an unapplied update');
  Object.assign(f.state.firmware,{status:'current',updateAvailable:false,current:'1.0.23.6'});f.state.device.firmware='1.0.23.6';f.render();
  assert.equal(dots().length,0);
  Object.assign(f.state.firmware,old().firmware);Object.assign(f.state.device,old().device);f.render();assert.equal(dots().length,1);
  f.state.device.connected=false;f.render();assert.equal(dots().length,0);f.unmount();
});

for(const language of ['zh-CN','en'])test(`actual Updates panel shows precise firmware target and native manual check in ${language}`,async()=>{
  const commands=[],nativeCalls=[],Button=Object.defineProperty(()=>null,'name',{value:'Button'}),Driver=()=>null;
  const ui=createVMEnvironment({
    './primitives':{Button,run:p=>ui.track(p)},'./codexKeys':{nativeCodexKeys:async body=>{nativeCalls.push(plain(body));return true;}},
    './StartupGuide':{useStartupCopy:()=> (zh,en)=>language==='en'?en:zh,OFFICIAL_DRIVER_URL:'https://drive.nuphy.io/#/setting',OfficialDriverAccess:Driver},
    '../../shared/firmware-onboarding.mjs':{availableFirmwareUpdate},'../../package.json':{default:{version:'fixture-version'}},
  });
  ui.modules['./useFirmwareCheck']=(await ui.load(new URL('../ui/src/useFirmwareCheck.ts',import.meta.url))).exports;
  const Component=(await ui.load(new URL('../ui/src/UpdatePreferences.tsx',import.meta.url))).exports.UpdatePreferences;
  const state=old(),panel=ui.mount(Component,{state,command:async body=>{commands.push(plain(body));state.firmware.checking=true;}});
  assert.match(textOf(panel.tree),/1\.0\.23\.6/);assert.match(textOf(panel.tree),/1\.0\.16\.6/);
  assert.equal(walkAll(panel.tree,node=>node.type==='a').length,0,'no direct link bypasses the native USB handoff');
  assert.equal(walkAll(panel.tree,node=>node.type===Driver).length,1,'reuse the native safe USB handoff');
  assert.ok(textOf(panel.tree).includes(language==='en'?'24 hours':'24 小时'));
  if(language==='en')assert.doesNotMatch(textOf(panel.tree),/[\u3400-\u9fff]/);
  const buttons=walkAll(panel.tree,node=>node.type===Button);
  buttons[0].props.onClick();await ui.settle(panel);assert.deepEqual(nativeCalls,[{kind:'checkForUpdates'}]);
  buttons[1].props.onClick();await ui.settle(panel);assert.deepEqual(commands,[{op:'checkFirmware'}]);
  assert.match(textOf(panel.tree),/正在检查键盘固件|Checking keyboard firmware/);
  assert.equal(walkAll(panel.tree,n=>n.type===Driver)[0].props.disabled,true);
  Object.assign(state.firmware,{checking:false,checkedAt:1234});panel.render();
  assert.match(textOf(panel.tree),/检查完成|Check complete/);
  assert.match(textOf(panel.tree),/1\.0\.23\.6/);
  assert.equal(walkAll(panel.tree,n=>n.type===Driver)[0].props.disabled,false);
  state.device.connected=false;panel.render();assert.equal(walkAll(panel.tree,node=>node.type===Driver).length,0);
  assert.equal(walkAll(panel.tree,node=>node.type===Button)[1].props.disabled,true);
  assert.doesNotMatch(textOf(panel.tree),/检查完成|Check complete/);
  panel.unmount();
});

test('Air75 V3 manual check distinguishes official version, app compatibility and stale results',async t=>{
  const Button=()=>null,Driver=()=>null;
  const ui=createVMEnvironment({
    './primitives':{Button,run:p=>ui.track(p)},'./codexKeys':{nativeCodexKeys:async()=>true},
    './StartupGuide':{useStartupCopy:()=>zh=>zh,OfficialDriverAccess:Driver},
    '../../shared/firmware-onboarding.mjs':{availableFirmwareUpdate},'../../package.json':{default:{version:'1.2.65'}},
  });
  ui.modules['./useFirmwareCheck']=(await ui.load(new URL('../ui/src/useFirmwareCheck.ts',import.meta.url))).exports;
  const {UpdatePreferences}=(await ui.load(new URL('../ui/src/UpdatePreferences.tsx',import.meta.url))).exports;
  const state=old(),fw=state.firmware;
  state.device.firmware='1.0.23.6';
  Object.assign(fw,{current:'1.0.23.6',latest:'2.0.2.8',latestSupported:true,checkedAt:100,pairedReceiverUpdate:true});
  let commands=0,fail=false;
  const panel=ui.mount(UpdatePreferences,{state,command:async()=>{
    commands++;
    if(fail)throw Error('unavailable');
    fw.checking=true;
  }});
  t.after(()=>panel.unmount());
  const check=()=>walkAll(panel.tree,n=>n.type===Button)[1].props.onClick();
  const actions=()=>walkAll(panel.tree,n=>n.type===Driver);
  const content=()=>textOf(panel.render());
  assert.match(content(),/1\.0\.23\.6.*2\.0\.2\.8/);
  assert.match(content(),/接收器/);
  check();check();await ui.settle(panel);
  assert.equal(commands,1);
  assert.match(content(),/正在检查键盘固件/);
  Object.assign(fw,{checking:false,status:'unavailable',error:'offline',stale:true,latestConfirmed:false});
  assert.match(content(),/未能确认/);assert.equal(actions().length,0);
  check();await ui.settle(panel);
  Object.assign(fw,{checking:false,status:'updateAvailable',error:null,stale:false,latestConfirmed:true,checkedAt:200});
  assert.match(content(),/检查完成.*2\.0\.2\.8/);assert.equal(actions().length,1);
  check();await ui.settle(panel);
  Object.assign(fw,{checking:false,checkedAt:300,latestSupported:false});
  assert.match(content(),/保留当前固件/);assert.equal(actions().length,0);
  state.device.connection={status:'updateRequired'};
  state.device.firmware='2.0.2.8';
  Object.assign(fw,{status:'current',updateAvailable:false,current:'2.0.2.8'});
  assert.match(content(),/更新 NuPhy Lab 软件/);assert.match(content(),/2\.0\.2\.8 已是最新/);
  assert.doesNotMatch(content(),/检查完成|接收器/);assert.equal(actions().length,0);
  fail=true;check();await ui.settle(panel);
  assert.match(content(),/未能确认/);assert.doesNotMatch(content(),/已是最新/);
  state.device.connectionSessionId='new';state.device.connection={status:'ready'};
  assert.match(content(),/已是最新/);assert.doesNotMatch(content(),/未能确认|检查完成|先更新/);
});
