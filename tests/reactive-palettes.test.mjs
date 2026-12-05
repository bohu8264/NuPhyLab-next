import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp, rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {validateEffectPalette, sampleEffectPalette, recolorEffectFrame} from '../shared/effect-palette.mjs';
import {KEYBOARD_MODEL_IDS} from '../shared/keyboard-models.mjs';
import {blank, getLayoutModel, setLayoutModel, airLayout} from '../shared/layout.mjs';
import {KEY_EFFECT_PRESETS} from '../shared/key-effects.mjs';
import {createTypingEffect, typingEffectThumbnail, triggerPlaybackConfig, typingEffectHasLight, validateTrigger} from '../shared/trigger.mjs';
import {AUDIO_EFFECTS} from '../shared/audio-effects.mjs';
import {audioThumbnail, createAudioPreview} from '../shared/audio-preview.mjs';
import {TriggerEffect} from '../server/trigger.mjs';
import {validateScene, Store} from '../server/storage.mjs';
import {fakeService, until} from './helpers/fake-service.mjs';

const black='#000000';
const palette=['#ff0000','#ff8800','#ff00ff'];
const appearance={colorMode:'colorful', color:black, palette};
const triggerIds=['cross','aurora-bloom',...KEY_EFFECT_PRESETS.map(effect=>effect.id)];
const lit=frame=>frame.flatMap((color,i)=>color===black?[]:[i]);

test('ordered palettes preserve stops, black pixels and source brightness, and reject malformed imports',()=>{
  assert.deepEqual(validateEffectPalette(['#FF0000','#FF8800','#FF00FF']),palette);
  assert.equal(sampleEffectPalette(palette,-1),palette[0]);
  assert.equal(sampleEffectPalette(palette,.25),'#ff4400');
  assert.equal(sampleEffectPalette(palette,1.2),palette.at(-1));
  for(const value of [null,[],['#123456'],Array(9).fill('#123456'),['#ffffff','red'],Array(2)]){
    assert.throws(()=>validateEffectPalette(value));
    assert.throws(()=>validateTrigger({effect:'cross',colorMode:'colorful',palette:value}));
    assert.throws(()=>validateScene({name:'broken',colors:blank(),audio:{effect:'comet',...appearance,palette:value}}));
  }
  const levels=['#ffffff','#808080',black,'#ffffff'];
  const layout=[0,1,2,3].map((index)=>({index,x:index,y:0,w:1}));
  const result=recolorEffectFrame(levels,appearance,layout);
  assert.equal(result[0],palette[0]);
  assert.equal(result[3],palette[2]);
  assert.equal(result[2],black);
  assert.equal(result[1].slice(1,3),'80');
  assert.deepEqual(recolorEffectFrame(levels,{colorMode:'single',color:'#00ff88'},layout),['#00ff88','#008044',black,'#00ff88']);
});

test('every typing design shares single- and multi-color frames with USB and retains the press mask',t=>{
  const original=getLayoutModel();
  t.after(()=>setLayoutModel(original));
  for(const model of KEYBOARD_MODEL_IDS) {
    const keys=setLayoutModel(model);
    for(const effect of triggerIds) {
      const config=triggerPlaybackConfig({effect,...appearance,speed:6},{brightness:69});
      assert.equal(typingEffectHasLight(config),true);
      const mono={...config,colorMode:'single',color:'#ff0000'};
      const usb=new TriggerEffect(),camera=createTypingEffect(keys,effect);
      usb.start(blank(),config);
      const levels=new Set();
      for(const now of [0,25,110,220,425,585,805,1000,1750]) {
        if(now===0 || now===110){
          const firstKey=keys.some(k=>k.code==='F4')?'F4':'Digit4';
          const code=now===0?firstKey:'Space';
          assert.ok(usb.fire(now,code));assert.ok(camera.fire(code,now));
        }
        const multi=camera.render(now,config), red=camera.render(now,mono);
        assert.deepEqual(multi,usb.render(now),model+' '+effect);
        assert.deepEqual(lit(red),lit(multi),model+' '+effect+' mask');
        // Every chosen stop is full red: compare the actual amplitude, including
        // shared tails of overlapping strikes, independently of the other channels.
        for(const index of lit(red)){
          assert.equal(multi[index].slice(1,3),red[index].slice(1,3));
          assert.equal(red[index].slice(3),'0000');
          if(multi[index].slice(3)!=='0000')levels.add(multi[index].slice(3));
        }
      }
      assert.ok(levels.size>1,model+' '+effect+' color progression');
      assert.deepEqual(lit(usb.render(3750)),[]);
      const thumbnail=typingEffectThumbnail(keys,config);
      assert.ok(thumbnail.some(c=>c!==black));
      assert.deepEqual(lit(typingEffectThumbnail(keys,mono)),lit(thumbnail));
      assert.notDeepEqual(thumbnail,typingEffectThumbnail(keys,{...config,palette:['#00ff00','#0000ff']}));
    }
  }
});

test('all audio previews change palette without changing particle timing, energy or unlit keys',()=>{
  for(const {id:effect} of AUDIO_EFFECTS) {
    const visual={effect,...appearance};
    const custom=createAudioPreview(airLayout,visual);
    const single=createAudioPreview(airLayout,{...visual,colorMode:'single',color:'#ff0000'});
    const levels=new Set();
    for(const time of [150,300,600,950,1350]){
      const color=custom.render(time), red=single.render(time);
      assert.deepEqual(lit(color),lit(red),effect);
      for(const i of lit(color)){
        assert.equal(color[i].slice(1,3),red[i].slice(1,3),effect+' amplitude');
        if(color[i].slice(3)!=='0000')levels.add(color[i].slice(3));
      }
    }
    assert.ok(levels.size>1,effect);
    const before=audioThumbnail(airLayout,visual);
    const after=audioThumbnail(airLayout,{...visual,palette:['#00ff00','#00ffff']});
    assert.notDeepEqual(before,after,effect+' thumbnail cache key');
    assert.deepEqual(lit(after),lit(before));
    assert.deepEqual(before,custom.render(600));
  }
});

test('saved scenes and partial audio settings survive restart, then restore the built-in palette', async t=>{
  const dir=await mkdtemp(join(tmpdir(),'nuphy-palette-'));
  t.after(()=>rm(dir,{recursive:true,force:true}));
  const store=await new Store(dir).load();
  const trigger=validateTrigger({effect:'aurora-bloom',...appearance});
  const audio={effect:'spectral-loom',...appearance};
  await store.saveScene({id:'key-color',name:'Halo',colors:blank(),trigger});
  await store.saveScene({id:'sound-color',name:'Weave',colors:blank(),audio});
  await store.settings({audio});
  await store.settings({audio:{sensitivity:2}});
  const live=await new Store(dir).load();
  assert.deepEqual(live.data.scenes.find(s=>s.id==='key-color').trigger,trigger);
  assert.deepEqual(live.data.scenes.find(s=>s.id==='sound-color').audio,audio);
  assert.deepEqual(live.data.settings.audio.palette,palette);
  await live.settings({audio:{palette:null}});
  assert.equal(Object.hasOwn((await new Store(dir).load()).data.settings.audio,'palette'),false);
  assert.deepEqual(live.data.scenes.find(s=>s.id==='sound-color').audio.palette,palette);
});

test('real service writes edited colors to simulated USB and changes audio palette without restarting capture',async t=>{
  const s=await fakeService(t,{outputIdentity:{transport:'USB',protocolReady:true}});
  const command=async body=>{const r=await s.command(body);assert.ok(r.ok,r.error);return r.result;};
  await command({op:'settings',settings:{brightness:100,codexEnabled:false,claudeEnabled:false}});
  for(const effect of ['cross','prism-relay','aurora-bloom']){
    assert.equal((await s.command({op:'triggerArm',colors:blank(),trigger:{effect,...appearance,palette:[black,black]}})).ok,false);
    await command({op:'triggerArm',colors:blank(),trigger:{effect,...appearance,palette:['#00ff00','#00ff00']}});
    const cursor=(await s.operations()).length;
    await command({op:'triggerFire',code:'F4'});
    const green=await until(s.operations,ops=>ops.slice(cursor).some(op=>op.op==='paint'&&op.colors.some(c=>c!==black)),effect+' USB');
    for (const op of green.slice(cursor).filter(op=>op.op==='paint'))
      assert.ok(op.colors.every(c=>/^#00[0-9a-f]{2}00$/i.test(c)),effect);
    await command({op:'triggerStop'});
  }
  await command({op:'audioInventory',systemSupported:true,devices:[],microphonePermission:false});
  await command({op:'settings',settings:{audio:{effect:'pulse',...appearance}}});
  assert.equal((await s.state()).audio.active,false);
  await command({op:'audioStart'});
  const session=(await s.state()).audio.session;
  for (const selected of [['#00ff00','#00ff00'],['#0000ff','#0000ff']]){
    await command({op:'settings',settings:{audio:{palette:selected}}});
    const cursor=(await s.operations()).length;
    await command({op:'audioPacket',session,status:'listening',rms:1,bands:Array(8).fill(.8)});
    const check=selected[0]==='#00ff00'?/^#00[0-9a-f]{2}00$/i:/^#0000[0-9a-f]{2}$/i;
    await until(s.operations,ops=>ops.slice(cursor).some(op=>op.op==='paint'&&op.colors.some(c=>c!==black)&&op.colors.every(c=>check.test(c))),'audio USB '+selected[0]);
    assert.equal((await s.state()).audio.session,session);
  }
  await command({op:'audioStop'});
  assert.equal((await s.state()).audio.capture.enabled,false);
});
