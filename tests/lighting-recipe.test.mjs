import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {KEYBOARD_MODEL_IDS} from '../shared/keyboard-models.mjs';
import {getLayoutForModel} from '../shared/layout.mjs';
import {renderAnimation} from '../shared/render-animation.mjs';
import {checkLightingDescription,describeLightingLayout,parseLightingDesign,normalizeLightingRecipe,renderLightingRecipe} from '../shared/lighting-recipe.mjs';
import {Store,validateScene} from '../server/storage.mjs';
import {fakeService} from './helpers/fake-service.mjs';

const red=normalizeLightingRecipe({palette:['#FF0000']});
const air='air75-v3', full='node100-hp';
const makeScene=(recipe,modelId,id='my-red')=>({id,name:'我的红灯',modelId,...renderLightingRecipe(recipe,modelId),lightingRecipe:recipe});
const program=(steps,extra={})=>normalizeLightingRecipe({version:2,steps,...extra});
const solid=color=>({palette:[color]});
const index=(model,code)=>getLayoutForModel(model).find(key=>key.code===code).index;

test('AI lighting keeps exact solid HEX on every visible key of all supported layouts',()=>{
  for(const model of KEYBOARD_MODEL_IDS){
    const keys=getLayoutForModel(model);
    const valid=new Set(keys.map(k=>k.index));
    const {colors,animation}=renderLightingRecipe(red,model);
    assert.equal(animation.effect,'static');
    colors.forEach((color,i)=>assert.equal(color,valid.has(i)?'#ff0000':'#000000',model+' '+i));
    assert.equal(validateScene(makeScene(red,model)).lightingRecipe.version,1);
  }
});

test('AI lighting validates the response, explicit directions and bounded physical accents',()=>{
  const object={name:'  极光  ',palette:['#008800','#FFFFFF'],accents:[{keys:['wasd','wasd'],color:'#FF0000'},{keys:['KeyA'],color:'#ABCDEF'}]};
  const parsed=parseLightingDesign(['```json',JSON.stringify(object),'```'].join('\n'));
  assert.equal(parsed.name,'极光');
  for(const model of KEYBOARD_MODEL_IDS){
    const keys=getLayoutForModel(model);
    const {colors}=renderLightingRecipe(parsed.recipe,model);
    const get=(code)=>colors[keys.find(k=>k.code===code).index];
    assert.equal(get('KeyA'),'#abcdef');assert.equal(get('KeyW'),'#ff0000');
    const backward=renderLightingRecipe({...parsed.recipe,direction:'left'},model).colors;
    assert.notEqual(get('Escape'),backward[keys.find(k=>k.code==='Escape').index]);
  }
  for(const invalid of [null,{}, {palette:[]},{palette:['red']},{palette:['#ffffff'],speed:11},{palette:['#ffffff'],brightness:-1},
    {palette:['#ffffff'],motion:'script'},{palette:['#ffffff'],accents:[{keys:['Unknown'],color:'#ff0000'}]},
    {palette:['#ffffff'],accents:[{keys:['constructor'],color:'#ff0000'}]}])assert.throws(()=>normalizeLightingRecipe(invalid));
  for(const raw of ['a'.repeat(16385),'almost JSON','{"code":"run()"}'])assert.throws(()=>parseLightingDesign(raw));
});

test('AI lighting renders native pulse and replayable flow and twinkle frames',()=>{
  const layout=getLayoutForModel(air);
  for(const motion of ['breathe','flow','twinkle']){
    const recipe=normalizeLightingRecipe({motion,palette:['#f80000','#0820ff'],speed:6,brightness:80});
    const {colors,animation}=renderLightingRecipe(recipe,air);
    assert.equal(animation.effect,motion==='breathe'?'pulse':'frames');
    assert.notDeepEqual(renderAnimation(colors,animation,0,layout),renderAnimation(colors,animation,400,layout));
    if(motion!=='breathe'){
      assert.equal(animation.frames.length,24);
      assert.deepEqual(renderAnimation(colors,animation,0,layout),renderAnimation(colors,animation,1600,layout));
    }
    assert.deepEqual(validateScene(makeScene(recipe,air)).lightingRecipe,recipe);
  }
});

test('AI color stops travel in order at full intensity and preserve their requested direction',()=>{
  const stops=['#ff69b4','#ffff00','#00ff00'];
  const make=direction=>program([{duration:3000,layers:[{palette:stops,pattern:'gradient',motion:'scroll',direction}]}]);
  const leftmost=getLayoutForModel(air).reduce((a,b)=>a.x+a.w/2 <= b.x+b.w/2 ? a : b).index;
  const rightmost=index(air,'PageUp');
  const right=renderLightingRecipe(make('right'),air);
  const left=renderLightingRecipe(make('left'),air);
  assert.equal(right.colors[leftmost],stops[0]);
  assert.equal(right.colors[rightmost],stops[2]);
  assert.equal(left.colors[leftmost],stops[2]);
  assert.equal(left.colors[rightmost],stops[0]);
  assert.equal(right.animation.frames.reduce((sum,frame)=>sum+frame.duration,0),3000);
  assert.notDeepEqual(right.animation.frames[12].colors,right.colors);
  for (const frame of right.animation.frames) {
    assert.ok(frame.colors.every(c=>c==='#000000' || parseInt(c.slice(1,3),16)+parseInt(c.slice(3,5),16)>=255));
  }
});

test('AI regions paint independently with key overrides, negative space and exact brightness',()=>{
  const scene=renderLightingRecipe(program([{duration:3600,layers:[
    {region:'left',palette:['#0011ff','#00ffcc'],motion:'scroll'},
    {...solid('#ff9300'),region:'right',motion:'breathe'},
    {...solid('#ffffff'),keys:['Space']},
    {...solid('#000000'),keys:['Escape']},
  ]}],{brightness:42}),air);
  const frames=scene.animation.frames;
  assert.equal(scene.animation.brightness,42);
  assert.ok(frames.every(({colors})=>colors[index(air,'Space')]==='#ffffff'&&colors[index(air,'Escape')]==='#000000'));
  assert.notEqual(frames[0].colors[index(air,'KeyE')],frames[12].colors[index(air,'KeyE')]);
  assert.equal(frames[0].colors[index(air,'PageUp')],'#ff9300');
  assert.equal(frames[18].colors[index(air,'PageUp')],'#140c00');
});

test('any bounded pixel pattern can travel without losing pixels on the physical typing area',()=>{
  const masks=[
    ['.1.1.','11111','11111','.111.','..1..'],
    ['..1..','.111.','..1..','..1..','.1.1.'],
    ['...2.','11122','...2.'],
    ['..1..','.121.','12221','..2..'],
    ['1...1','11..1','1.1.1','1..11','1...1'],
  ];
  for (const model of KEYBOARD_MODEL_IDS) {
    const geometry=describeLightingLayout(model);
    const keys=getLayoutForModel(model);
    assert.equal(geometry.rows.flat().length,keys.length);
    assert.ok(geometry.pixelColumns>=9);
    for (const pixels of masks) {
      const base={palette:['#ffcc22','#ffffff'],pixels,motion:'move'};
      const render=direction=>renderLightingRecipe(program([{layers:[{...base,direction}]}]),model).animation.frames;
      const stats=frame=>{
        const visible=keys.filter(key=>frame.colors[key.index]!=='#000000');
        return {count:visible.length,center:visible.reduce((sum,key)=>sum+key.x+key.w/2,0)/visible.length};
      };
      const right=render('right'), left=render('left');
      assert.ok(stats(right[0]).count>=5);
      assert.ok(stats(right.at(-1)).center>stats(right[0]).center+2);
      assert.ok(stats(left[0]).center>stats(left.at(-1)).center+2);
      assert.ok(right.every(frame=>stats(frame).count===stats(right[0]).count));
    }
  }
});

test('AI scenes support per-key flashing, multi-step timing, and a bounded frame count',()=>{
  const staged=program([
    {duration:700,layers:[{...solid('#00ff66'),keys:['wasd']}]},
    {duration:1200,layers:[{...solid('#ffffff'),keys:['arrows'],motion:'blink',cycles:2}]},
    {duration:350,layers:[solid('#000000')]},
  ],{loop:false});
  const scene=renderLightingRecipe(staged,air);
  assert.equal(scene.animation.loop,false);
  assert.equal(renderAnimation(scene.colors,scene.animation,600)[index(air,'KeyW')],'#00ff66');
  assert.equal(renderAnimation(scene.colors,scene.animation,900)[index(air,'ArrowUp')],'#ffffff');
  assert.equal(renderAnimation(scene.colors,scene.animation,1100)[index(air,'ArrowUp')],'#000000');
  assert.ok(renderAnimation(scene.colors,scene.animation,2500).every(color=>color==='#000000'));
  const long=program(Array.from({length:8},()=>({duration:9987,layers:[{...solid('#12de34'),motion:'chase'}]})));
  const {frames}=renderLightingRecipe(long,air).animation;
  assert.ok(frames.length<=120);
  assert.ok(frames.every(frame=>frame.duration>=80&&frame.duration<=10000));
  assert.equal(frames.reduce((sum,frame)=>sum+frame.duration,0),9987*8);
});

test('explicit instructions repair simple plans and reject different valid-looking designs',()=>{
  const modelPlan=program([{layers:[{pattern:'solid',palette:['#000000','#006600']}]}]);
  const {recipe,issue}=checkLightingDescription(modelPlan,'#3FA7D6 到 #FBE38A 渐变向左移动，亮度 37%',air);
  assert.equal(issue,undefined);
  assert.equal(recipe.brightness,37);
  assert.deepEqual(recipe.steps[0].layers[0].palette,['#3fa7d6','#fbe38a']);
  assert.equal(recipe.steps[0].layers[0].direction,'left');
  assert.equal(recipe.steps[0].layers[0].motion,'scroll');
  const named = checkLightingDescription(modelPlan,'紫色、青色、橙色渐变从上到下滚动，只播放一次',air);
  assert.equal(named.issue,undefined);
  assert.deepEqual(named.recipe.steps[0].layers[0].palette,['#a020f0','#00ffff','#ffa500']);
  assert.equal(named.recipe.steps[0].layers[0].direction,'down');
  assert.equal(named.recipe.loop,false);
  const mono = checkLightingDescription(program([{layers:[solid('#ffffff')]}]),'纯白色渐变流动',air);
  assert.equal(mono.issue,undefined);
  const white=renderLightingRecipe(mono.recipe,air);
  assert.ok(white.animation.frames.length>5);
  assert.ok(white.colors.includes('#ffffff') && white.colors.includes('#1f1f1f'));
  assert.ok(white.animation.frames.every(frame=>frame.colors.every(c=>c.slice(1,3)===c.slice(3,5)&&c.slice(3,5)===c.slice(5,7))));
  assert.notDeepEqual(white.animation.frames[8].colors,white.colors);
  const cases=[
    ['只要 #224466','color'],
    ['暖珊瑚色到岩灰渐变','gradient'],
    ['画出一个小人向右移动','shape'],
    ['全键盘闪烁','flashing'],
  ];
  const red=program([{layers:[solid('#ff0000')]}]);
  for (const [prompt,expected] of cases) assert.equal(checkLightingDescription(red,prompt,air).issue,expected);
  assert.equal(checkLightingDescription(red,'常亮红色，不要 #224466 渐变也不需要移动',air).issue,undefined);
  const hiddenPalette=program([{layers:[{palette:['#0011ff','#123456'], pixels:['111','...']}]}]);
  assert.equal(checkLightingDescription(hiddenPalette,'画出 #123456 字样',air).issue,'color');
  const fnOnly=program([{layers:[{...solid('#ffffff'),keys:['F5']}]}]);
  assert.equal(checkLightingDescription(fnOnly,'F5亮白色','air65-v3').issue,'keys');
  for (const bad of [
    {version:2,steps:[]},
    {version:2,steps:[{duration:50,layers:[solid('#110033')]}]},
    {version:2,steps:[{layers:[{...solid('#110033'),pixels:['2'] }]}]},
    {version:2,steps:[{layers:[{...solid('#110033'),motion:'move'}]}]},
  ]) assert.throws(()=>normalizeLightingRecipe(bad));
});

test('layered AI artworks save and reopen identically while reprojecting to another keyboard',async t=>{
  const dir=await mkdtemp(path.join(tmpdir(),'nuphy-ai-layered-'));
  t.after(()=>rm(dir,{recursive:true,force:true}));
  const original=program([{layers:[
    {...solid('#001133'),motion:'breathe'},
    {...solid('#ffffff'),pixels:['111','..1','.1.'],motion:'move'},
    {...solid('#ff6600'),keys:['Enter']},
  ]}]);
  const store=await new Store(dir).load();
  await store.saveScene(makeScene(original,air,'layered'));
  const reopened=await new Store(dir).load();
  for (const model of [air,full]) {
    const saved=reopened.scenesForModel(model).find(scene=>scene.id==='layered');
    assert.deepEqual(saved.lightingRecipe,original);
    const expected=renderLightingRecipe(original,model);
    assert.deepEqual(saved.colors,expected.colors);
    assert.deepEqual(saved.animation,expected.animation);
  }
});

test('AI work persists, projects, renames across layouts, exports and keeps manual edits',async t=>{
  const dir=await mkdtemp(path.join(tmpdir(),'nuphy-ai-work-'));t.after(()=>rm(dir,{recursive:true,force:true}));
  const store=await new Store(dir).load();
  await store.saveScene(makeScene(red,air));
  await store.saveScene(makeScene(red,air));
  await store.saveScene({...makeScene(red,air,'ordinary'),lightingRecipe:undefined});
  const projected=store.scenesForModel(full);
  assert.equal(projected.length,1);assert.equal(projected[0].modelId,full);
  assert.strictEqual(projected,store.scenesForModel(full));
  assert.deepEqual(projected[0].colors,renderLightingRecipe(red,full).colors);
  await store.saveScene({...projected[0],name:'火红'});
  const reopened=await new Store(dir).load();
  assert.equal(reopened.scenesForModel(air).find(s=>s.id==='my-red').name,'火红');
  const original=reopened.scenesForModel(full)[0];
  await reopened.importScenes([JSON.parse(JSON.stringify(original))]);
  assert.equal(reopened.scenesForModel(air).filter(s=>s.lightingRecipe).length,2);
  const old=reopened.scenesForModel(air).find(s=>s.id==='ordinary');
  await assert.rejects(reopened.saveScene({...old,...renderLightingRecipe(red,full),modelId:full}));
  const changed=structuredClone(reopened.scenesForModel(air).find(s=>s.id==='my-red'));
  changed.colors[getLayoutForModel(air)[0].index]='#123456';
  const manual=await reopened.saveScene(changed);
  assert.equal(manual.lightingRecipe,undefined);
  assert.equal(manual.colors[getLayoutForModel(air)[0].index],'#123456');
  assert.ok(!reopened.scenesForModel(full).some(s=>s.id==='my-red'));
  assert.equal(validateScene({...old,lightingRecipe:{bad:true}}).lightingRecipe,undefined);
});

test('AI preview uses the current USB session and rejects stale playback before hardware writes',async t=>{
  const s=await fakeService(t,{freshLibrary:true,skipInitialConnect:true,storedSettings:{autoConnect:false}});
  const scene=makeScene(red,air);
  assert.equal((await s.command({op:'saveScene',scene})).ok,true);
  assert.equal((await s.operations()).filter(v=>v.op==='paint').length,0);
  assert.equal((await s.command({op:'connect'})).ok,true);
  const session=(await s.state()).device.connectionSessionId;
  assert.ok(session);
  const send=async(op,id,design)=>s.command({op,connectionSessionId:id,...renderLightingRecipe(design,air)});
  const before=(await s.operations()).filter(v=>v.op==='paint').length;
  assert.equal((await send('preview',session+'-old',red)).ok,false);
  assert.equal((await s.operations()).filter(v=>v.op==='paint').length,before);
  assert.equal((await send('preview',session,red)).ok,true);
  assert.ok((await s.operations()).some(v=>v.op==='paint'));
  const pulse=normalizeLightingRecipe({...red,motion:'breathe'});
  assert.equal((await send('play',session,pulse)).ok,true);
  assert.equal((await s.state()).playback.mode,'animation');
});
