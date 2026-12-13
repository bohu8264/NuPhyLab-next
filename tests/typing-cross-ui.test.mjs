import test from 'node:test';
import assert from 'node:assert/strict';
import {createVMEnvironment,plain,walkAll,textOf} from './helpers/source-ui-vm.mjs';
import {airLayout,blank,getLayoutForModel} from '../shared/layout.mjs';
import * as appearance from '../shared/render-animation.mjs';
import * as triggers from '../shared/trigger.mjs';
import * as typing from '../shared/typing-cross.mjs';
import * as aurora from '../shared/aurora-bloom.mjs';

const animation={effect:'static',direction:'right',speed:4,loop:true,frames:[],brightness:50};
const cross={code:'Space',count:3,intervalMs:600,effect:'cross',color:'#ffffff',speed:4};
const scene=()=>({name:'My editable cross',colors:blank(),animation:{...animation},trigger:{...cross}});

test('ISO lighting uses one physical origin per press and keeps ordinary DOM input available',async()=>{
  const f=await fixture(), {window,timers}=f.env;
  window.webkit={messageHandlers:{typingLightPreview:{postMessage:async()=>true}}};
  window.performance.timeOrigin=10000;
  const layout=getLayoutForModel('air75-v3-iso');
  f.state.playback.mode='trigger';
  f.state.trigger={...f.state.trigger,armed:true,monitor:'window',config:{...cross}};
  const hook=f.env.mount(()=>{f.triggerModule.useTriggerKeys(f.state,f.props.command,layout);return null;});
  const dom=(code,timeStamp)=>window.dispatchEvent({type:'keydown',code,timeStamp});
  const hid=(code,aliasKeyCode,time)=>window.dispatchEvent({type:'nuphylab:typing-light-key',
    detail:{code,aliasKeyCode,timeMs:10000+time}});
  const flush=()=>{for(const [id,fire] of timers){timers.delete(id);fire();}};
  const codes=()=>f.commands.map(command=>command.code);
  window.dispatchEvent({type:'nuphylab:typing-light-factory-search',detail:{active:false,iso:true}});
  dom('Backquote',100);hid('IntlBackslash',50,101);
  hid('Backquote',10,300);dom('IntlBackslash',301);
  dom('IntlBackslash',600);hid('IntlBackslash',50,601); // WebKit already exposes the physical position
  hid('Backquote',50,800);dom('Backquote',801); // Windows layer uses the straight map
  flush();
  assert.deepEqual(codes(),['IntlBackslash','Backquote','IntlBackslash','Backquote']);
  dom('Backquote',1000);flush(); // ordinary second keyboard, no matching HID
  assert.equal(codes().at(-1),'Backquote');
  window.dispatchEvent({type:'nuphylab:typing-light-factory-search',detail:{active:false,iso:false}});
  dom('IntlBackslash',1300);hid('Backquote',10,1300);
  assert.deepEqual(codes().slice(4),['Backquote','IntlBackslash']);
  hook.unmount();f.unmount();
});

async function fixture(draft=scene()){
  let now=1000,nextFrame=1,draftWrites=0,prevented=0;
  const frames=new Map(),commands=[],notices=[];
  const env=createVMEnvironment({
    './i18n':{t:value=>value,useLanguage:()=> 'zh-CN'},
    'lucide-react':new Proxy({},{get:(_object,key)=>'Icon:'+String(key)}),
    './rangeStyle':{rangeStyle:()=>({})},
    './ColorWheel':{ColorWheel:'FixtureColorWheel'},
    './TriggerKeyRecorder':{TriggerKeyRecorder:'FixtureKeyRecorder'},
    './Keyboard':{Keyboard:'FixtureKeyboard',lightingPeak:()=>255},
    './GamePanel':{GamePanel:'FixtureGamePanel'},
    './presets':{DEFAULT_COLOR:'#dc847b',heartColors:()=>blank()},
    './types':{blankColors:blank},
    './primitives':{Button:'Button',Switch:'Switch',run:promise=>env.track(promise)},
    './useWorkspaceLayout':{useWorkspaceLayout:()=>({mode:'flow',style:{},headerRef:{},gridRef:{},stageRef:{},keyboardRef:{},auxiliaryRef:{},returnToKeyboard(){}})},
    './connection-copy-v7':{canvasCaption:()=>'',connectionCopy:value=>value?.zh??'',keyboardActionHint:()=>''},
    '../../shared/device-status.mjs':{lightingUnavailableMessage:()=>''},
    '../../shared/render-animation.mjs':appearance,
    '../../shared/trigger.mjs':triggers,
    '../../shared/typing-cross.mjs':typing,
    '../../shared/aurora-bloom.mjs':aurora,
  });
  env.modules['./lightingKeyEvents']=(await env.load(new URL('../ui/src/lightingKeyEvents.ts',import.meta.url))).exports;
  env.window.performance={now:()=>now};
  env.window.matchMedia=()=>({matches:false,addEventListener(){},removeEventListener(){}});
  env.window.requestAnimationFrame=callback=>{const id=nextFrame++;frames.set(id,callback);return id;};
  env.window.cancelAnimationFrame=id=>frames.delete(id);
  const triggerModule=(await env.load(new URL('../ui/src/TriggerPanel.tsx',import.meta.url))).exports;
  env.modules['./TriggerPanel']=triggerModule;
  const Studio=(await env.load(new URL('../ui/src/Studio.tsx',import.meta.url))).exports.Studio;
  const state={settings:{brightness:27},device:{connected:true,armed:false,protocolReady:true,modelId:'air75-v3',connectionSessionId:'cross-ui',capabilities:{perKey:true}},
    firmware:{compatible:true},playback:{mode:'idle',playing:false},game:{status:'idle'},colors:blank(),scenes:[],
    trigger:{armed:false,flashing:false,completed:0,config:{...cross},monitor:'off'}};
  const props={mode:'trigger',layout:airLayout,state,draft:structuredClone(draft),
    setDraft:next=>{props.draft=next;draftWrites++;},command:async body=>{
      commands.push(structuredClone(body));
      if(body.op==='triggerArm'){
        state.device.armed=true;state.playback={mode:'trigger',playing:false,editorId:body.editorId};state.colors=blank();
        state.trigger={...state.trigger,armed:true,flashing:false,config:structuredClone(body.trigger),monitor:'global'};
      }else if(body.op==='triggerStop'){
        state.device.armed=false;state.playback={mode:'idle',playing:false};state.trigger.armed=false;state.trigger.monitor='off';
      }
      return{};
    },notify:message=>notices.push(message),onSave(){},onBrowsePresets(){},onEditCodexColors(){}};
  const studio=env.mount(Studio,props);let panel;
  function render(){
    studio.update(props);
    const child=walkAll(studio.tree,node=>node.type===triggerModule.TriggerPanel)[0];
    assert.ok(child,'cross/legacy trigger panel should remain in the Studio property column');
    if(panel)panel.update(child.props);else panel=env.mount(child.type,child.props);
    studio.render();
  }
  const nodes=()=>[...walkAll(studio.tree,()=>true),...walkAll(panel.tree,()=>true)];
  const button=label=>nodes().find(node=>node.props?.onClick&&textOf(node)===label);
  const textarea=()=>walkAll(panel.tree,node=>node.type==='textarea')[0];
  const colors=()=>plain(walkAll(studio.tree,node=>node.type==='FixtureKeyboard')[0].props.colors);
  const frame=at=>{now=at;const work=[...frames.values()];frames.clear();for(const callback of work)callback(at);render();};
  const inputElement={value:'typed secret'};
  const focus=()=>{textarea().props.ref.current=inputElement;env.document.activeElement=inputElement;textarea().props.onFocus();render();};
  const key=(code,{at=now,repeat=false}={})=>{
    now=at;focus();
    env.window.dispatchEvent({type:'keydown',code,repeat,target:inputElement,preventDefault(){prevented++;}});
    render();
  };
  const click=async label=>{const control=button(label);assert.ok(control,label);assert.ok(!control.props.disabled,label+' disabled');control.props.onClick();await env.settle(panel);render();await env.settle(studio);render();};
  render();
  return{env,triggerModule,props,state,studio,get panel(){return panel;},nodes,button,textarea,colors,frame,key,focus,click,render,frames,commands,notices,
    writes:()=>draftWrites,prevented:()=>prevented,unmount(){panel.unmount();studio.unmount();}};
}

test('read-only USB blocks Studio output despite stale capabilities and keeps page preview available',async t=>{
  const f=await fixture();
  t.after(()=>f.unmount());
  for (const capabilities of [{perKey:true},undefined]) {
    Object.assign(f.state.device,{readOnly:true,capabilities});
    f.render();
    const output=f.button('启用按键触发');
    assert.equal(output.props.disabled,true);
    await output.props.onClick();
    await f.env.settle(f.studio);
    await f.click('试放一次');
    assert.ok(f.frames.size>0,'local animation was queued');
    assert.deepEqual(f.commands,[],'neither the output handler nor local preview sent a hardware command');
    assert.ok(!f.button('保存作品').props.disabled);
  }
  f.state.device.readOnly=false;f.render();
  assert.ok(!f.button('启用按键触发').props.disabled);
});

test('cross editor exposes colour/speed and removes legacy pattern controls while preserving appearance',async()=>{
  const draft=scene();draft.animation.colorOverride='#0080ff';
  const f=await fixture(draft),wheel=f.nodes().find(node=>node.type==='FixtureColorWheel');
  assert.ok(wheel);assert.equal(wheel.props.color,'#ffffff');
  assert.equal(f.nodes().some(node=>node.type==='FixtureKeyRecorder'),false);
  assert.equal(f.button('编辑图案'),undefined);assert.equal(f.button('清空画板'),undefined);
  assert.equal(f.button('试闪一次'),undefined);assert.ok(f.button('试放一次'));
  wheel.props.onChange('#FF0000');f.render();
  const speed=f.nodes().find(node=>node.props['aria-label']==='扩散速度');
  assert.equal(speed.props.min,'1');assert.equal(speed.props.max,'10');
  speed.props.onChange({target:{value:'7'}});f.render();
  assert.equal(f.props.draft.trigger.color,'#ff0000');assert.equal(f.props.draft.trigger.speed,7);
  assert.equal(Object.hasOwn(f.props.draft.animation,'colorOverride'),false);
  assert.equal(f.props.draft.animation.brightness,50);
  assert.deepEqual(f.props.draft.colors,blank());
  assert.deepEqual(f.colors(),typing.typingCrossThumbnail(airLayout,'#800000'));
  assert.deepEqual(f.commands,[]);f.unmount();
});

test('typing preview layers actual key waves without saving text or automatically arming the keyboard',async()=>{
  const draft=scene();draft.trigger.color='#ff0000';
  const f=await fixture(draft),before=structuredClone(f.props.draft),writes=f.writes();
  assert.equal(f.frames.size,0,'opening the editor cannot start a loop');
  assert.equal(f.textarea().props.value,undefined);assert.equal(f.textarea().props.onChange,undefined);
  const reference=new typing.TypingCross(airLayout);
  f.key('KeyA',{at:1000});reference.fire('KeyA',1000);f.frame(1050);
  assert.deepEqual(f.colors(),reference.render(1050,{color:'#800000',speed:4}));
  f.key('KeyL',{at:1100});reference.fire('KeyL',1100);f.key('KeyL',{at:1110,repeat:true});f.frame(1160);
  assert.deepEqual(f.colors(),reference.render(1160,{color:'#800000',speed:4}));
  const onlyLast=new typing.TypingCross(airLayout);onlyLast.fire('KeyL',1100);
  assert.notDeepEqual(f.colors(),onlyLast.render(1160,{color:'#800000',speed:4}));
  assert.equal(f.prevented(),0);assert.equal(f.writes(),writes);assert.deepEqual(f.props.draft,before);
  assert.deepEqual(f.commands,[]);assert.equal(f.state.trigger.armed,false);
  f.frame(2000);assert.ok(f.colors().every(color=>color==='#000000'));assert.equal(f.frames.size,0);
  await f.click('试放一次');assert.equal(f.frames.size,1);assert.deepEqual(f.commands,[]);
  f.unmount();assert.equal(f.frames.size,0);
});

test('cross arms a blank source with appearance once, shows truthful hardware output, applies settings and stays armed after a wave',async()=>{
  const draft=scene();draft.trigger.color='#ff0000';
  const f=await fixture(draft);
  assert.equal(f.button('启用按键触发').props.disabled,false,'generated trajectories do not need a source pattern');
  await f.click('启用按键触发');
  const owner=f.commands[0].editorId;assert.ok(owner);
  assert.deepEqual(f.commands[0],{op:'triggerArm',colors:blank(),trigger:{...cross,color:'#800000'},editorId:owner,connectionSessionId:'cross-ui'});
  assert.equal(f.props.draft.trigger.color,'#ff0000','submitted brightness cannot be baked into saved source colour');
  f.state.colors=Array(84).fill('#123456');f.state.trigger.flashing=true;f.render();
  const wheel=f.nodes().find(node=>node.type==='FixtureColorWheel');wheel.props.onChange('#00ff00');f.render();
  assert.deepEqual(f.colors(),Array(84).fill('#123456'),'armed editor must show actual output while the next colour is only a draft');
  assert.equal(f.commands.length,1);
  assert.ok(textOf(f.panel.tree).includes('颜色和速度已修改，点击应用设置更新键盘。'));
  f.key('KeyA',{at:1000});assert.equal(f.frames.size,0,'armed output cannot be replaced by a local page preview');
  await f.click('应用设置');
  assert.equal(f.commands[1].op,'triggerArm');assert.equal(f.commands[1].trigger.color,'#008000');
  assert.equal(f.props.draft.trigger.color,'#00ff00');
  await f.click('试放一次');assert.deepEqual(f.commands[2],{op:'triggerFire',code:'Space',expectedEffect:'cross',editorId:owner,connectionSessionId:'cross-ui'});
  f.state.colors=blank();f.state.trigger.flashing=false;f.render();
  assert.equal(f.state.trigger.armed,true);assert.ok(f.button('关闭按键触发'));
  assert.ok(textOf(f.studio.tree).includes('等待按键 · 每次按键产生独立光波'));
  await f.click('关闭按键触发');assert.equal(f.commands.at(-1).op,'triggerStop');f.unmount();
});

test('legacy trigger controls and configured-key fallback remain unchanged',async()=>{
  const draft=scene();draft.trigger={code:'KeyB',count:2,intervalMs:800};draft.colors=Array(84).fill('#ff0000');
  const f=await fixture(draft);
  assert.ok(f.nodes().find(node=>node.type==='FixtureKeyRecorder'));
  assert.equal(f.nodes().some(node=>node.type==='FixtureColorWheel'),false);
  assert.equal(f.textarea(),undefined);assert.ok(f.button('编辑图案'));
  assert.equal(f.button('试闪一次').props.disabled,true);
  await f.click('启用按键触发');
  assert.deepEqual(f.commands[0],{op:'triggerArm',colors:Array(84).fill('#800000'),trigger:draft.trigger});
  await f.click('试闪一次');assert.deepEqual(f.commands[1],{op:'triggerFire'});f.unmount();
});

for (const effect of ['cross','aurora-bloom']) test(effect+' canvas keys preview locally, and fire only the same editor output', async t=>{
  const draft=scene();
  if(effect==='aurora-bloom') draft.trigger={code:'Space',count:3,intervalMs:600,effect,speed:4};
  const f=await fixture(draft);t.after(()=>f.unmount());
  const key=()=>walkAll(f.studio.tree,node=>node.type==='FixtureKeyboard')[0].props;
  const f4=airLayout.find(k=>k.code==='F4').index;
  const copy=structuredClone(f.props.draft);
  assert.equal(key().onKey,undefined,'no paint or drag handler in interactive mode');
  key().onGameKey(f4);f.frame(1050);
  const Engine=effect==='cross'?typing.TypingCross:aurora.AuroraBloom;
  const expected=new Engine(airLayout);expected.fire('F4',1000);
  assert.deepEqual(f.colors(),expected.render(1050,triggers.triggerPlaybackConfig(draft.trigger,draft.animation)));
  assert.deepEqual(f.commands,[]);assert.deepEqual(f.props.draft,copy);
  f.props.editorId='library-editor';f.render();
  await f.click('启用按键触发');
  key().onGameKey(f4);assert.deepEqual(f.commands.at(-1),{op:'triggerFire',code:'F4',expectedEffect:effect,editorId:'library-editor',connectionSessionId:'cross-ui'});
  const count=f.commands.length;
  for(const [target,prop,value] of [
    [f.state.playback,'editorId','other-editor'],[f.state.trigger.config,'effect','different-effect'],
    [f.state.device,'readOnly',true],[f.state.device,'protocolReady',false],[f.state.device,'protocolReady',undefined],[f.state.device,'connected',false],
    [f.state.device,'connectionSessionId',undefined],[f.state.device.capabilities,'perKey',false],
    [f.state.firmware,'compatible',false],[f.props,'connectionDisplay',{stateId:'attention'}],
  ]){
    const old=target[prop];target[prop]=value;f.render();key().onGameKey(f4);
    assert.equal(f.commands.length,count,prop+' must not fire the active keyboard');
    assert.ok(f.frames.size,prop+' can still preview locally');
    target[prop]=old;f.render();
  }
  assert.deepEqual(f.props.draft,copy);assert.equal(f.writes(),0);
});

test('Aurora opens in the generated effect editor and uses its artwork brightness on the device',async()=>{
  const draft=scene();
  draft.trigger={code:'Space',count:3,intervalMs:600,effect:'aurora-bloom',speed:4};
  const f=await fixture(draft);
  assert.equal(f.nodes().some(node=>node.type==='FixtureColorWheel'),false);
  assert.equal(f.nodes().some(node=>node.type==='FixtureKeyRecorder'),false);
  assert.equal(f.button('编辑图案'),undefined);
  assert.equal(f.button('启用按键触发').props.disabled,false);
  assert.deepEqual(f.colors(),appearance.applyArtworkAppearance(aurora.auroraBloomThumbnail(airLayout),{brightness:50}));
  f.key('KeyF',{at:1000});f.frame(1200);
  const reference=new aurora.AuroraBloom(airLayout);
  reference.fire('KeyF',1000);
  assert.deepEqual(f.colors(),reference.render(1200,triggers.triggerPlaybackConfig(draft.trigger,draft.animation)));
  assert.deepEqual(f.commands,[]);
  await f.click('启用按键触发');
  assert.ok(f.commands[0].editorId);
  assert.deepEqual(f.commands[0],{op:'triggerArm',colors:blank(),trigger:{...draft.trigger,brightness:50},editorId:f.commands[0].editorId,connectionSessionId:'cross-ui'});
  assert.equal(Object.hasOwn(f.props.draft.trigger,'brightness'),false);
  f.unmount();
});

test('window cross fallback forwards supported typing/modifier keys once without blocking their normal action',async()=>{
  const f=await fixture(),state=f.state;state.playback.mode='trigger';state.trigger={...state.trigger,armed:true,monitor:'window',config:{...cross}};
  const hook=f.env.mount(()=>{f.triggerModule.useTriggerKeys(state,f.props.command,airLayout);return null;});
  let prevented=0;
  const dispatch=(code,patch={})=>f.env.window.dispatchEvent({type:'keydown',code,repeat:false,defaultPrevented:false,
    metaKey:false,ctrlKey:false,altKey:false,shiftKey:false,target:{isContentEditable:true},preventDefault(){prevented++;},...patch});
  dispatch('KeyA');dispatch('ShiftLeft',{shiftKey:true});dispatch('F13');dispatch('KeyA',{repeat:true});dispatch('MediaPlayPause');
  dispatch('KeyL',{defaultPrevented:true});await f.env.settle(hook);
  assert.deepEqual(f.commands,[{op:'triggerKey',code:'KeyA'},{op:'triggerKey',code:'ShiftLeft'},{op:'triggerKey',code:'PrintScreen'},{op:'triggerKey',code:'F8'}]);
  assert.equal(prevented,0);
  state.trigger.config={code:'Space',count:3,intervalMs:600};hook.render();
  dispatch('KeyA');dispatch('Space',{shiftKey:true});dispatch('Space');await f.env.settle(hook);
  assert.deepEqual(f.commands.at(-1),{op:'triggerKey',code:'Space'});assert.equal(f.commands.length,5);
  hook.unmount();dispatch('Space');assert.equal(f.commands.length,5);f.unmount();
});

test('focused editor receives a native media-row press with no WebKit keydown and releases the observer on blur',async()=>{
  const f=await fixture();
  const subscriptions=[];
  f.env.window.webkit={messageHandlers:{typingLightPreview:{postMessage:async value=>subscriptions.push(value.active)}}};
  f.focus();
  assert.deepEqual(subscriptions,[true]);
  const native=()=>f.env.window.dispatchEvent({type:'nuphylab:typing-light-key',detail:{code:'F12',modified:false}});
  native();f.frame(1040);
  const reference=new typing.TypingCross(airLayout);
  reference.fire('F12',1000);
  assert.deepEqual(f.colors(),reference.render(1040,{color:'#808080',speed:4}));
  assert.notEqual(f.colors()[airLayout.find(key=>key.code==='F12').index],'#000000');
  f.textarea().props.onBlur();f.env.document.activeElement=null;f.render();
  assert.deepEqual(subscriptions,[true,false]);
  f.frame(2400);native();assert.equal(f.frames.size,0);
  assert.deepEqual(f.commands,[]);f.unmount();
});

test('window fallback pairs rapid presses across two sources, distinguishes dedicated Print, and gates legacy flash',async()=>{
  const f=await fixture(), {window,document,timers}=f.env;
  const subscriptions=[];
  window.webkit={messageHandlers:{typingLightPreview:{postMessage:async x=>subscriptions.push(x.active)}}};
  window.performance.timeOrigin=10000;
  const state=f.state;
  state.trigger={...state.trigger,armed:true,monitor:'window',config:{...cross}};state.playback.mode='trigger';
  const hook=f.env.mount(()=>{f.triggerModule.useTriggerKeys(state,f.props.command,airLayout);return null;});
  const codes=()=>f.commands.map(x=>x.code);
  const dom=(code,timeStamp,extra={})=>window.dispatchEvent({type:'keydown',code,timeStamp,...extra});
  const native=(code,time,extra={})=>window.dispatchEvent({type:'nuphylab:typing-light-key',detail:{code,timeMs:time+10000,...extra}});
  native('F1',100);native('F1',113);dom('F1',101);dom('F1',114);
  dom('F1',140);dom('F1',170);native('F1',141);native('F1',171);
  assert.deepEqual(codes(),Array(4).fill('F1'));
  dom('F13',300);native('F1',301,{aliasKeyCode:105});
  native('F1',400,{aliasKeyCode:105});dom('PrintScreen',400);
  dom('F13',550);
  for (const [id,fire] of timers) {timers.delete(id);fire();}
  assert.deepEqual(codes().slice(4),['F1','F1','PrintScreen']);
  dom('Unidentified',600,{key:'AudioVolumeDown'});assert.equal(codes().at(-1),'F11');
  state.trigger.config={code:'F8',count:1,intervalMs:200};hook.render();
  const total=f.commands.length;
  native('F7',620);native('F8',630,{modified:true});native('F8',680);
  assert.deepEqual(codes().slice(total),['F8']);
  state.trigger.monitor='global';hook.render();native('F8',720);dom('F8',720);
  assert.deepEqual(codes().slice(total),['F8']);
  assert.equal(subscriptions.at(-1),false);
  document.hidden=false;hook.unmount();f.unmount();
});

test('single-key flash needs an identifiable F key while any-key waves include shared reports and a dedicated calculator',async()=>{
  const f=await fixture(),{window,timers}=f.env;
  window.webkit={messageHandlers:{typingLightPreview:{postMessage:async()=>{}}}};
  window.performance.timeOrigin=10000;
  const events=[];
  const {watchLightingKeys}=f.env.modules['./lightingKeyEvents'];
  const monitor=(layout,config)=>watchLightingKeys(layout,code=>events.push(code),true,config);
  const dom=(code,t)=>window.dispatchEvent({type:'keydown',code,timeStamp:t});
  const native=(code,t,shared=false)=>window.dispatchEvent({type:'nuphylab:typing-light-key',detail:{code,timeMs:t+10000,shared}});
  const finish=()=>{for (const [id,fn] of timers) {timers.delete(id);fn();}};
  const offSingle=monitor(airLayout,'F12');
  for (const key of ['AudioVolumeUp','F12']) {
    dom(key,100);native('F12',101,true);native('F12',201,true);dom(key,200);
    finish();assert.deepEqual(events,[],'the same volume report as the knob has no single-key identity');
  }
  dom('AudioVolumeUp',400);finish();assert.deepEqual(events,[],'DOM-only volume cannot establish single F12');
  native('F12',600);dom('F12',600);dom('F12',700);native('F12',700);dom('F12',800);finish();offSingle();
  assert.deepEqual(events,['F12','F12','F12'],'unique F12 works in both orders and the standard DOM fallback');
  events.length=0;
  const offAir=monitor(airLayout);
  native('F12',1000,true);dom('AudioVolumeUp',1000);
  dom('LaunchCalculator',1100);native('LaunchCalculator',1100);offAir();
  assert.deepEqual(events,['F12']);
  const {getLayoutForModel}=await import('../shared/layout.mjs');
  for (const model of ['node100-hp','node100-lp']) {
    events.length=0;
    const offNode=monitor(getLayoutForModel(model));
    dom('LaunchCalculator',1300);native('LaunchCalculator',1300);
    native('LaunchCalculator',1400);dom('LaunchCalculator',1400);
    window.dispatchEvent({type:'keydown',code:'LaunchApp2',key:'LaunchCalculator',timeStamp:1500});native('LaunchCalculator',1500);
    dom('LaunchApp2',1600);
    assert.deepEqual(events,['LaunchCalculator','LaunchCalculator','LaunchCalculator']);offNode();
  }
  f.unmount();
});

test('confirmed factory search fires a single F4 in either delivery order while ordinary Space and Command still work', async t => {
  const f=await fixture();
  t.after(()=>f.unmount());
  const {window, timers}=f.env;
  window.webkit={messageHandlers:{typingLightPreview:{postMessage:async()=>{}}}};
  window.performance.timeOrigin=10000;
  window.nuphyFactorySearchLightActive=true;
  const keys=[];
  const {watchLightingKeys}=f.env.modules['./lightingKeyEvents'];
  const stop=watchLightingKeys(airLayout,code=>keys.push(code),true);
  t.after(stop);
  const dom=(code,timeStamp,metaKey=false)=>window.dispatchEvent({type:'keydown',code,timeStamp,metaKey,
    preventDefault(){assert.fail('lighting must leave the original event untouched');}});
  const native=t=>window.dispatchEvent({type:'nuphylab:typing-light-key',detail:{code:'F4',shared:true,
    timeMs:10000+t,factorySearch:{commandTimeMs:10000+t,spaceTimeMs:10000+t}}});
  const flush=()=>{for(const [id,callback] of timers){timers.delete(id);callback();}};
  dom('Space',100);dom('MetaLeft',101);native(100);
  native(200);dom('MetaLeft',202);dom('Space',201);
  dom('Space',301);native(300);dom('MetaLeft',303);
  flush();
  assert.deepEqual(keys,['F4','F4','F4']);
  native(400);dom('Space',400);dom('Space',405);dom('MetaLeft',400);
  flush();assert.deepEqual(keys.splice(3),['F4','Space'],'a consumed alias cannot cancel a second Space');
  keys.length=0;
  dom('Space',505);dom('MetaLeft',510);dom('MetaLeft',501);native(500);
  flush();assert.deepEqual(keys,['F4','MetaLeft'],'only the nearest Command press is consumed');
  keys.length=0;
  dom('MetaLeft',600);dom('Space',765,true);dom('Space',900);
  flush();assert.deepEqual(keys,['MetaLeft','Space','Space'],'manual shortcuts and ordinary spaces retain their origins');
  keys.length=0;
  dom('Space',950);flush();dom('MetaLeft',950);native(950);flush();
  assert.deepEqual(keys,['Space','MetaLeft'],'a delayed bridge callback cannot add a third wave after fallback');
  keys.length=0;
  dom('Space',1000);window.dispatchEvent({type:'nuphylab:typing-light-factory-search',detail:{active:false}});
  dom('Space',1100);dom('MetaLeft',1130);native(1130);
  assert.deepEqual(keys,['Space','Space','MetaLeft'],'ordinary keys are immediate outside calibration');
  window.dispatchEvent({type:'nuphylab:typing-light-factory-search',detail:{active:true}});
  dom('Space',1200);f.env.document.hidden=true;f.env.document.dispatchEvent({type:'visibilitychange'});
  flush();assert.deepEqual(keys,['Space','Space','MetaLeft'],'hidden windows discard pending lights');
});

test('single F4 rule accepts dedicated F4 but ignores the shared factory search report', async t=>{
  const f=await fixture();t.after(()=>f.unmount());
  const {window}=f.env;
  window.webkit={messageHandlers:{typingLightPreview:{postMessage:async()=>{}}}};
  window.nuphyFactorySearchLightActive=true;
  window.performance.timeOrigin=10000;
  const seen=[];
  const stop=f.env.modules['./lightingKeyEvents'].watchLightingKeys(airLayout,code=>{if(code==='F4')seen.push(code);},true,'F4');
  t.after(stop);
  const detail={code:'F4',shared:true,timeMs:10100,factorySearch:{commandTimeMs:10100,spaceTimeMs:10100}};
  window.dispatchEvent({type:'keydown',code:'Space',timeStamp:100});
  window.dispatchEvent({type:'nuphylab:typing-light-key',detail});
  window.dispatchEvent({type:'keydown',code:'MetaLeft',timeStamp:100});
  assert.deepEqual(seen,[]);
  window.dispatchEvent({type:'nuphylab:typing-light-key',detail:{code:'F4',timeMs:10104}});
  window.dispatchEvent({type:'keydown',code:'F4',timeStamp:104});
  assert.deepEqual(seen,['F4'],'a dedicated F4 beside a factory chord remains identifiable');
});

test('Studio F4 grid button handles one pointer press across a drag, and supports accessibility and keyboard activation', async t=>{
  const f=await fixture();t.after(()=>f.unmount());
  const {env}=f;
  const {keyboardGeometry}=env.modules['./keyboard-geometry'];
  env.modules['./keyboard-geometry.json']={default:keyboardGeometry};
  env.modules['./keyboard-geometry']=(await env.load(new URL('../ui/src/keyboard-geometry.ts',import.meta.url))).exports;
  env.modules['./i18n']={t:v=>v,language:()=> 'zh'};
  const {Keyboard}=(await env.load(new URL('../ui/src/Keyboard.tsx',import.meta.url))).exports;
  await f.click('启用按键触发');
  const board=env.mount(Keyboard,walkAll(f.studio.tree,n=>n.type==='FixtureKeyboard')[0].props);
  t.after(()=>board.unmount());
  const group=walkAll(board.tree,n=>n.props?.role==='group')[0].props;
  const key=walkAll(board.tree,n=>n.type==='button'&&n.props['aria-label'].startsWith('F4 '))[0].props;
  assert.equal(key['data-led'],4);
  let index=4, capture=null;
  env.document.elementFromPoint=()=>({closest:()=>({dataset:{led:String(index)}})});
  const box={contains:()=>true,setPointerCapture:id=>{capture=id;},hasPointerCapture:id=>capture===id,releasePointerCapture:()=>{capture=null;}};
  const event={button:0,buttons:1,isPrimary:true,pointerId:1,currentTarget:box,clientX:10,clientY:10,preventDefault(){}};
  group.onPointerDown(event);index=19;group.onPointerMove(event);group.onPointerUp(event);key.onClick({detail:1});
  assert.deepEqual(f.commands.filter(cmd=>cmd.op==='triggerFire').map(cmd=>cmd.code),['F4']);
  key.onClick({detail:0});
  let prevented=false;key.onKeyDown({key:'Enter',repeat:false,preventDefault(){prevented=true;}});
  assert.equal(prevented,true,'cancel the default synthesized mouse click after keyboard activation');
  key.onKeyDown({key:'Enter',repeat:true,preventDefault(){}});
  assert.deepEqual(f.commands.filter(cmd=>cmd.op==='triggerFire').map(cmd=>cmd.code),['F4','F4','F4']);
  assert.equal(f.writes(),0);
});
