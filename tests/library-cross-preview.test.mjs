import test from 'node:test';
import assert from 'node:assert/strict';
import {createVMEnvironment,plain,walkAll,textOf} from './helpers/source-ui-vm.mjs';
import {airLayout} from '../shared/layout.mjs';
import geometry from '../ui/src/keyboard-geometry.json' with {type:'json'};
import * as appearance from '../shared/render-animation.mjs';
import * as triggers from '../shared/trigger.mjs';
import * as presetKinds from '../shared/presets.mjs';
import {KEY_EFFECT_PRESETS} from '../shared/key-effects.mjs';
import * as audioPreview from '../shared/audio-preview.mjs';
import * as typing from '../shared/typing-cross.mjs';
import * as aurora from '../shared/aurora-bloom.mjs';

const animation={effect:'static',direction:'right',speed:4,loop:true,frames:[]};
const preset=()=>({id:'typingCross',name:'一石二鸟',category:'pattern',description:'Fixture cross',
  colors:Array(84).fill('#ffffff'),animation:{...animation,colorOverride:'#80c040',brightness:50},
  trigger:{code:'Space',count:3,intervalMs:600,effect:'cross',color:'#ffffff',speed:4}});

async function fixture(catalog=[preset()],scenes=[],connected=true){
  const commands=[],loads=[],plays=[],frames=new Map(),listeners=new Set();let now=1000,nextFrame=1,prevented=0;
  const Keyboard='FixtureKeyboard';
  const env=createVMEnvironment({
    './i18n':{t:value=>value,useLanguage:()=> 'zh-CN',dateLocale:()=> 'zh-CN'},
    'lucide-react':new Proxy({},{get:(_target,key)=>'Icon:'+String(key)}),
    './api':{exportScenes(){throw Error('Unexpected export');}},
    './Keyboard':{Keyboard,lightingPeak:()=>255},
    './primitives':{Button:'Button',Empty:'Empty',Modal:'Modal',run:promise=>env.track(promise)},
    './presets':{presetCatalog:()=>catalog},
    './connection-copy-v7':{connectionCopy:pair=>pair?.zh??''},
    '../../shared/device-status.mjs':{lightingUnavailableMessage:()=>''},
    '../../shared/render-animation.mjs':appearance,
    '../../shared/trigger.mjs':triggers,
    '../../shared/presets.mjs':presetKinds,
    '../../shared/audio-preview.mjs':audioPreview,
  });
  env.modules['./lightingKeyEvents']=(await env.load(new URL('../ui/src/lightingKeyEvents.ts',import.meta.url))).exports;
  env.window.performance={now:()=>now};
  env.window.requestAnimationFrame=callback=>{const id=nextFrame++;frames.set(id,callback);return id;};
  env.window.cancelAnimationFrame=id=>frames.delete(id);
  env.window.matchMedia=()=>({matches:false,addEventListener(){},removeEventListener(){}});
  const add=env.window.addEventListener,remove=env.window.removeEventListener;
  env.window.addEventListener=(kind,callback)=>{if(kind==='keydown')listeners.add(callback);add(kind,callback);};
  env.window.removeEventListener=(kind,callback)=>{if(kind==='keydown')listeners.delete(callback);remove(kind,callback);};
  const Library=(await env.load(new URL('../ui/src/Library.tsx',import.meta.url))).exports.Library;
  const props={layout:airLayout,state:{device:{connected,capabilities:{perKey:true}},settings:{brightness:100},
    firmware:{compatible:true},scenes},command:async body=>commands.push(body),
  onLoad:value=>loads.push(value),onPlay:value=>plays.push(value),onNew(){},notify(){}};
  const library=env.mount(Library,props);
  const nodes=()=>walkAll(library.tree,()=>true);
  const article=id=>nodes().find(node=>node.type==='article'&&node.key===id);
  const previewNode=id=>walkAll(article(id),node=>typeof node.type==='function'&&node.type.name==='PresetKeyboard')[0];
  const first=previewNode(catalog[0].id),preview=env.mount(first.type,first.props);
  const updatePreview=()=>{library.render();const node=previewNode(catalog[0].id);preview.update(node.props);};
  const toggle=()=>{const button=walkAll(article(catalog[0].id),node=>node.props?.className==='lab-library-preview')[0];button.props.onClick();updatePreview();};
  const key=(code,{repeat=false,at=now}={})=>{now=at;env.window.dispatchEvent({type:'keydown',code,repeat,preventDefault(){prevented++;}});preview.render();};
  const clickKey=(index,at=now)=>{now=at;preview.tree.props.onGameKey(index);preview.render();};
  const frame=at=>{now=at;const work=[...frames.values()];frames.clear();for(const callback of work)callback(at);preview.render();};
  return{env,props,library,preview,nodes,article,toggle,key,clickKey,frame,frames,listeners,commands,loads,plays,
    colors:()=>plain(preview.tree.props.colors),prevented:()=>prevented,
    unmount(){preview.unmount();library.unmount();}};
}

test('the built-in Aurora card previews clicked keys offline and listens for typing only after opting in',async()=>{
  const bloom={id:'aurora-bloom',name:'极光晕染',category:'motion',description:'Fixture aurora',
    colors:Array(84).fill('#000000'),animation,trigger:{code:'Space',count:3,intervalMs:600,effect:'aurora-bloom',speed:4}};
  const f=await fixture([bloom],[],false);
  const config=triggers.triggerPlaybackConfig(bloom.trigger,bloom.animation);
  const index=airLayout.find(key=>key.code==='KeyF').index;
  assert.deepEqual(f.colors(),aurora.auroraBloomThumbnail(airLayout));
  assert.equal(f.listeners.size,0);
  assert.ok(f.nodes().some(n=>n.type==='div'&&n.props.className==='lab-library-art lab-library-reactive-art'));
  assert.ok(f.nodes().find(n=>n.props.className==='lab-library-play-v8').props.disabled);
  const reference=new aurora.AuroraBloom(airLayout);
  f.clickKey(index,1000);
  reference.fire('KeyF',1000);
  f.frame(1190);
  assert.deepEqual(f.colors(),reference.render(1190,config));
  assert.notEqual(f.colors()[index],'#000000');
  f.frame(3200);
  assert.ok(f.colors().every(color=>color==='#000000'),'pointer preview fades back to dark');
  f.key('KeyF',{at:3201});assert.equal(f.frames.size,0);
  f.toggle();assert.equal(f.listeners.size,1);
  f.key('KeyL',{at:3300});
  reference.fire('KeyL',3300);
  f.frame(3490);assert.deepEqual(f.colors(),reference.render(3490,config));
  f.toggle();
  assert.equal(f.frames.size,0);
  assert.equal(f.listeners.size,0);
  assert.deepEqual(f.colors(),aurora.auroraBloomThumbnail(airLayout));
  assert.deepEqual(f.commands,[]);assert.deepEqual(f.loads,[]);assert.deepEqual(f.plays,[]);
  f.unmount();
});

test('Library cross Eye waits for real keys, ignores repeats, layers independent waves and never writes hardware',async()=>{
  const f=await fixture();
  assert.deepEqual(f.colors(),typing.typingCrossThumbnail(airLayout,'#406020'));
  f.toggle();
  assert.ok(textOf(f.library.tree).includes('等待按键 · 每次按键产生独立光波'));
  assert.ok(f.colors().every(color=>color==='#000000'));
  assert.equal(f.frames.size,0,'waiting for keys must not start an automatic animation loop');
  assert.equal(f.listeners.size,1);
  f.frame(1000);assert.ok(f.colors().every(color=>color==='#000000'));
  const reference=new typing.TypingCross(airLayout);
  f.key('KeyA',{at:1000});reference.fire('KeyA',1000);
  f.frame(1030);assert.deepEqual(f.colors(),reference.render(1030,{color:'#406020',speed:4}));
  assert.ok(f.colors().some(color=>color!=='#000000'));
  f.key('KeyL',{at:1050});reference.fire('KeyL',1050);
  f.key('KeyL',{at:1060,repeat:true});f.key('MediaPlayPause',{at:1070});reference.fire('F8',1070);
  f.frame(1120);
  assert.deepEqual(f.colors(),reference.render(1120,{color:'#406020',speed:4}));
  const onlyLast=new typing.TypingCross(airLayout);onlyLast.fire('KeyL',1050);
  assert.notDeepEqual(f.colors(),onlyLast.render(1120,{color:'#406020',speed:4}),'the second press must retain the first wave tail');
  assert.equal(f.prevented(),0,'typing must retain its normal browser behavior');
  assert.deepEqual(f.commands,[]);assert.deepEqual(f.loads,[]);assert.deepEqual(f.plays,[]);
  f.frame(2000);assert.ok(f.colors().every(color=>color==='#000000'));assert.equal(f.frames.size,0);
  f.frame(3000);assert.ok(f.colors().every(color=>color==='#000000'));
  f.key('Space',{at:3000});assert.equal(f.frames.size,1,'a new key can start another independent wave');
  f.toggle();assert.equal(f.frames.size,0);assert.equal(f.listeners.size,0);
  assert.deepEqual(f.colors(),typing.typingCrossThumbnail(airLayout,'#406020'));
  f.key('KeyA',{at:3100});assert.equal(f.frames.size,0);
  f.unmount();
});

test('cross preview applies effective speed and removes pending frames/listeners on unmount',async()=>{
  const value=preset();value.trigger.speed=8;
  const f=await fixture([value]);f.toggle();f.key('Space',{at:1000});f.frame(1120);
  const reference=new typing.TypingCross(airLayout);reference.fire('Space',1000);
  assert.deepEqual(f.colors(),reference.render(1120,{color:'#406020',speed:8}));
  f.frame(1401);assert.ok(f.colors().every(color=>color==='#000000'));assert.equal(f.frames.size,0);
  f.key('KeyA',{at:1500});assert.equal(f.frames.size,1);
  f.unmount();assert.equal(f.frames.size,0);assert.equal(f.listeners.size,0);
});

test('saved cross thumbnails use the edited trigger colour, hue and artwork brightness instead of a fixed white canvas',async()=>{
  const saved={...preset(),id:'saved-red-cross',name:'My edited cross',
    animation:{...animation,hueShift:120,brightness:50},trigger:{...preset().trigger,color:'#ff0000'}};
  const f=await fixture([preset()],[saved]);
  f.nodes().find(node=>node.type==='button'&&textOf(node)==='我的作品').props.onClick();f.library.render();
  const keyboard=walkAll(f.article(saved.id),node=>node.type==='FixtureKeyboard')[0];
  assert.deepEqual(plain(keyboard.props.colors),typing.typingCrossThumbnail(airLayout,'#008000'));
  assert.ok(keyboard.props.colors.some(color=>color!=='#000000'));
  assert.ok(keyboard.props.colors.every(color=>/^#00[0-9a-f]{2}00$/.test(color)));
  assert.deepEqual(f.commands,[]);f.unmount();
});

test('ordinary preset Eye retains its existing automatic page-only animation',async()=>{
  const ordinary={...preset(),id:'ordinary',trigger:undefined,animation:{...animation,effect:'pulse'},colors:Array(84).fill('#ff0000')};
  const f=await fixture([ordinary]);f.toggle();
  assert.equal(f.listeners.size,0);assert.equal(f.frames.size,0);
  assert.equal(f.env.timers.size,1);assert.ok(f.colors().some(color=>color!=='#000000'));
  f.toggle();assert.equal(f.env.timers.size,0);assert.deepEqual(f.commands,[]);f.unmount();
});

test('white silhouette keys remain distinct from unlit keys in the lighting preview', async () => {
  const env = createVMEnvironment({
    './keyboard-geometry.json': {__esModule:true, default:geometry},
    './i18n': {t:value=>value, language:()=>'en'},
  });
  env.modules['./keyboard-geometry'] = (await env.load(new URL('../ui/src/keyboard-geometry.ts', import.meta.url))).exports;
  const {Keyboard} = (await env.load(new URL('../ui/src/Keyboard.tsx', import.meta.url))).exports;
  const colors = Array(84).fill('#000000');
  colors[1] = '#f2f2f2';
  const props = {modelId:'air75-v3', layout:airLayout, colors, mini:true};
  const keyboard = env.mount(Keyboard, {...props, lightPreview:true});
  const capColors = () => walkAll(keyboard.tree, n => n.props?.style?.['--key-color'])
    .map(n => n.props.style['--key-color']);
  assert.deepEqual(capColors().slice(0,2), ['#000000','#f2f2f2']);
  keyboard.update({...props, lightPreview:false});
  assert.deepEqual(capColors().slice(0,2), ['#FCFCFC','#f2f2f2']);
  keyboard.unmount();
});

test('both library effects light the actual F1–F12 positions with native, DOM and duplicate deliveries',async()=>{
  for(const id of ['cross','aurora-bloom']){
    const value=preset();
    value.trigger=id==='cross' ? value.trigger : {effect:id,code:'Space',count:3,intervalMs:600,speed:4};
    const f=await fixture([value]);
    const {window,document}=f.env,calls=[];
    window.webkit={messageHandlers:{typingLightPreview:{postMessage:async value=>calls.push(value.active)}}};
    f.toggle();assert.deepEqual(calls,[true]);
    const ref=id==='cross'?new typing.TypingCross(airLayout):new aurora.AuroraBloom(airLayout);
    const config=triggers.triggerPlaybackConfig(value.trigger,value.animation);
    const keyDown=(code,at)=>window.dispatchEvent({type:'keydown',code,timeStamp:at});
    const native=(code,at)=>window.dispatchEvent({type:'nuphylab:typing-light-key',detail:{code,timeMs:at+10000}});
    window.performance.timeOrigin=10000;
    for(let index=1;index<=12;index++){
      const code='F'+index,at=1000+2000*index;
      f.frame(at);
      if(index%3===0)native(code,at);
      else if(index%3===1){native(code,at);keyDown(code,at+1);}
      else{keyDown(code,at);native(code,at+1);}
      ref.fire(code,at);
      f.frame(at+45);
      assert.deepEqual(f.colors(),ref.render(at+45,config),code);
    }
    document.hidden=true;document.dispatchEvent({type:'visibilitychange'});
    native('F1',40000);keyDown('F1',40000);
    assert.deepEqual(calls,[true,false]);
    document.hidden=false;document.dispatchEvent({type:'visibilitychange'});f.toggle();
    assert.deepEqual(calls,[true,false,true,false]);assert.deepEqual(f.commands,[]);
    f.unmount();
  }
});

test('Prism Chase keeps the visible round when switching from mouse to keyboard preview', async () => {
  const work=presetKinds.createPresets(airLayout).find(item=>item.id==='prism-chase');
  const f=await fixture([work],[],false);
  const initial=f.colors(), targets=airLayout.filter(key=>initial[key.index]!=='#000000');
  assert.ok(targets.length>=5 && targets.length<=8);
  f.clickKey(targets[0].index,1000); f.frame(1010);
  const moved=f.colors();
  assert.equal(moved.filter((c,i)=>c!==initial[i]).length,2);
  f.toggle();
  assert.deepEqual(f.colors(),moved);
  f.key(targets[0].code,{at:1020}); f.frame(1020);
  assert.deepEqual(f.colors(),moved);
  f.key(targets[1].code,{at:1100}); f.frame(1100);
  assert.deepEqual(airLayout.filter(key=>f.colors()[key.index]!=='#000000'),[targets[1]]);
  f.toggle();
  f.frame(4000);
  assert.ok(f.colors().filter(c=>c!=='#000000').length>=5);
  assert.equal(f.frames.size,0);
  assert.deepEqual(f.commands,[]);
  f.unmount();
});

test('new key-triggered cards preview the clicked function key offline and clear when they fade', async () => {
  const catalog=presetKinds.createPresets(airLayout);
  const index=airLayout.find(key=>key.code==='F4').index;
  for(const {id} of KEY_EFFECT_PRESETS){
    const work=catalog.find(item=>item.trigger?.effect===id);
    assert.ok(work,id);
    const f=await fixture([work],[],false);
    f.clickKey(index,1000);f.frame(1000);
    assert.notEqual(f.colors()[index],'#000000',id);
    assert.equal(f.colors().filter(color=>color!=='#000000').length,1,id);
    f.frame(5000);assert.equal(f.frames.size,0);
    assert.equal(f.listeners.size,0);assert.deepEqual(f.commands,[]);assert.deepEqual(f.plays,[]);
    f.unmount();
  }
});

test('audio cards preview a simulated beat offline and preserve settings only on explicit edit or play', async () => {
  const work=presetKinds.createPresets(airLayout).find(item=>item.audio?.effect==='bass-iris');
  const offline=await fixture([work],[],false);
  assert.equal(offline.env.timers.size,0);
  const thumbnail=offline.preview.tree;
  offline.preview.render();
  assert.equal(offline.preview.tree,thumbnail,'an unrelated state poll reuses the idle keyboard');
  assert.ok(offline.nodes().find(n=>n.props.className==='lab-library-play-v8').props.disabled);
  offline.toggle();assert.equal(offline.env.timers.size,1);assert.equal(offline.listeners.size,0);
  const initial=offline.colors();
  offline.frame(1650);
  for(const callback of offline.env.timers.values())callback();
  offline.preview.render();
  assert.notDeepEqual(offline.colors(),initial);
  offline.toggle();assert.equal(offline.env.timers.size,0);
  assert.deepEqual(offline.commands,[]);assert.deepEqual(offline.plays,[]);assert.deepEqual(offline.loads,[]);
  offline.unmount();
  const connected=await fixture([work]);
  const open=connected.nodes().find(n=>n.type==='Button'&&textOf(n)==='律动设置');
  open.props.onClick();assert.deepEqual(connected.plays,[]);
  connected.nodes().find(n=>n.props.className==='lab-library-play-v8').props.onClick();
  for(const scene of [...connected.loads,...connected.plays]){
    assert.deepEqual(plain(scene.audio),work.audio);
    assert.notEqual(scene.audio,work.audio);assert.equal(scene.id,undefined);
  }
  connected.unmount();
});

test('library color controls retain single and multicolor choices across preview, play, save and reopen',async()=>{
  const catalog=presetKinds.createPresets(airLayout);
  const cases=[
    {...catalog[0],id:'still',animation:{...catalog[0].animation,effect:'static'}},
    catalog.find(work=>work.animation.effect==='frames'&&!work.audio&&!work.trigger),
    catalog.find(work=>work.trigger?.effect==='aurora-bloom'),
    catalog.find(work=>work.audio?.effect==='pitch-ribbon'),
  ];
  for(const original of cases){
    assert.ok(original);
    const before=structuredClone(original),f=await fixture([original]);
    const find=(tree,check)=>{const child=walkAll(tree,check)[0];assert.ok(child);return child;};
    const pick=(tree,text)=>find(tree,n=>typeof n.props?.onClick==='function'&&textOf(n)===text);
    const panel=(id)=>{
      const child=find(f.article(id),n=>n.type?.name==='EffectColorEditor');
      return f.env.mount(child.type,child.props);
    };
    const colorInput=(id,label)=>{
      const child=find(panel(id).tree,n=>n.type?.name==='ColorStop'&&n.props.label===label);
      return find(f.env.mount(child.type,child.props).tree,n=>n.props?.['aria-label']===label+' HEX');
    };
    const edit=(id,label,value)=>{colorInput(id,label).props.onChange({target:{value}});f.library.render();};
    pick(f.article(original.id),'配色').props.onClick();f.library.render();
    pick(panel(original.id).tree,'单色').props.onClick();f.library.render();
    edit(original.id,'灯效颜色','#d04020');
    pick(panel(original.id).tree,'彩色').props.onClick();f.library.render();
    edit(original.id,'颜色 1','#20bb44');edit(original.id,'颜色 2','#5224fe');
    pick(panel(original.id).tree,'单色').props.onClick();f.library.render();
    assert.equal(colorInput(original.id,'灯效颜色').props.value,'#D04020');
    pick(panel(original.id).tree,'彩色').props.onClick();f.library.render();
    assert.equal(colorInput(original.id,'颜色 2').props.value,'#5224FE');
    const preview=find(f.article(original.id),n=>n.type?.name==='PresetKeyboard').props.preset;
    const visual=work=>work.audio??work.trigger??work.animation;
    assert.deepEqual(plain(visual(preview).palette.slice(0,2)),['#20bb44','#5224fe']);
    assert.equal(f.commands.length,0);assert.equal(f.plays.length,0);
    find(f.article(original.id),n=>n.props?.className==='lab-library-play-v8').props.onClick();
    assert.deepEqual(plain(visual(f.plays[0])),plain(visual(preview)));
    pick(f.article(original.id),'存入我的作品').props.onClick({currentTarget:null});f.library.render();
    let modal=find(f.library.tree,n=>n.type==='Modal');
    pick(modal.props.footer,'保存').props.onClick();await f.env.settle(f.library);
    const saved=f.commands.at(-1).scene;
    assert.notEqual(saved.id,original.id);assert.deepEqual(plain(visual(saved)),plain(visual(preview)));
    assert.deepEqual(original,before,'built-in catalog is immutable');
    f.props.state.scenes=[saved];pick(f.library.tree,'我的作品').props.onClick();f.library.render();
    pick(f.article(saved.id),'配色').props.onClick();f.library.render();
    assert.equal(colorInput(saved.id,'颜色 1').props.value,'#20BB44');
    edit(saved.id,'颜色 1','#001122');
    pick(f.article(saved.id),'保存配色').props.onClick({currentTarget:null});f.library.render();
    modal=find(f.library.tree,n=>n.type==='Modal');pick(modal.props.footer,'保存').props.onClick();await f.env.settle(f.library);
    assert.equal(f.commands.at(-1).scene.id,saved.id);assert.equal(visual(f.commands.at(-1).scene).palette[0],'#001122');
    f.unmount();
  }
});
