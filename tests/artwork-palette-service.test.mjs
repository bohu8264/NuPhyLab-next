import test from 'node:test';
import assert from 'node:assert/strict';
import {blank, airLayout} from '../shared/layout.mjs';
import {scaleColor, renderAnimation} from '../shared/render-animation.mjs';
import {fakeService, until} from './helpers/fake-service.mjs';

const base=blank();
for(const [code,color] of [['KeyQ','#163040'],['KeyG','#e8457d'],['Space','#ffffff']])
  base[airLayout.find(k=>k.code===code).index]=color;
const blue={colorMode:'single',color:'#4488ff'};
const custom={colorMode:'colorful',palette:['#ee1111','#eeaa44','#441188']};
const wireAt=(frame,brightness)=>frame.map(c=>scaleColor(c,brightness/100));

async function fixture(t){
  const s=await fakeService(t,{outputIdentity:{transport:'USB',protocolReady:true}});
  const command=async body=>{const r=await s.command(body);assert.ok(r.ok,r.error);return r.result;};
  await command({op:'settings',settings:{brightness:100,codexEnabled:false,claudeEnabled:false}});
  const wire=async()=>(await s.operations()).filter(op=>op.op==='paint').at(-1)?.colors;
  return {s,command,wire};
}

test('static play and precolored brush preview preserve the chosen colors through USB redraw, and Restore releases the keyboard',async t=>{
  const {s,command,wire}=await fixture(t);
  for(const appearance of [{hueShift:-80,colorOverride:'#e0aa31'},blue,custom,{}]){
    const animation={effect:'static',brightness:65,...appearance};
    const expected=renderAnimation(base,animation,0);
    await command({op:'settings',settings:{brightness:100}});
    await command({op:'play',colors:base,animation});
    assert.deepEqual(await wire(),expected);
    const cursor=(await s.operations()).length;
    await command({op:'settings',settings:{brightness:40}});
    const redraws=(await s.operations()).slice(cursor).filter(op=>op.op==='paint');
    assert.ok(redraws.length>0);
    for(const op of redraws) assert.deepEqual(op.colors,wireAt(expected,40),'static redraw must not expose the uncolored source');
    await command({op:'preview',colors:expected,animation}); // Studio sends final brush pixels
    await command({op:'settings',settings:{brightness:80}});
    assert.deepEqual(await wire(),wireAt(expected,80),'preview must not color the same pixels twice');
  }
  await command({op:'restore'});
  assert.equal((await s.state()).device.armed,false);
  assert.equal((await s.operations()).filter(op=>['restore','paint'].includes(op.op)).at(-1).op,'restore');
});

test('frame, move, wave and pulse playback send preview-equivalent USB output at start and on paused redraw',async t=>{
  const {s,command,wire}=await fixture(t);
  const first=base.slice(), second=base.slice().reverse();
  second[second.length-1]='#000000';
  for(const effect of ['frames','move','wave','pulse']){
    for(const appearance of [blue,custom]){
      const animation={effect,speed:10,loop:true,direction:'right',brightness:74,...appearance,
        ...(effect==='frames'?{frames:[{colors:first,duration:160},{colors:second,duration:240}]}:{})};
      await command({op:'settings',settings:{brightness:100}});
      const cursor=(await s.operations()).length;
      await command({op:'play',colors:base,animation});
      const initial=renderAnimation(base,animation,0);
      const ops=await until(s.operations,items=>items.slice(cursor).some(op=>op.op==='paint'),effect+' first frame');
      assert.deepEqual(ops.slice(cursor).find(op=>op.op==='paint').colors,initial,effect+' first wire frame');
      await until(s.state,state=>state.previewColors.some((c,i)=>c!==initial[i]),effect+' motion');
      const paused=await command({op:'pause'});
      await command({op:'settings',settings:{brightness:41}});
      const frozen=renderAnimation(base,animation,paused.elapsed);
      assert.deepEqual(await wire(),wireAt(frozen,41),effect+' paused USB frame');
      assert.deepEqual((await s.state()).previewColors,frozen,effect+' paused page preview');
      await command({op:'restore'});
    }
  }
});

test('invalid palette requests leave the previous audio session and paused artwork usable',async t=>{
  const {s,command,wire}=await fixture(t);
  const animation={effect:'pulse',...blue};
  await command({op:'play',colors:base,animation});
  const paused=await command({op:'pause'});
  const bad={op:'play',colors:blank(),animation:{effect:'static',colorMode:'colorful',palette:['invalid']}};
  assert.equal((await s.command(bad)).ok,false);
  await command({op:'settings',settings:{brightness:60}});
  assert.deepEqual(await wire(),wireAt(renderAnimation(base,animation,paused.elapsed),60));
  await command({op:'restore'});
  await command({op:'audioInventory',systemSupported:true,devices:[],microphonePermission:false});
  await command({op:'audioStart'});
  const session=(await s.state()).audio.session;
  assert.equal((await s.command(bad)).ok,false);
  assert.equal((await s.state()).audio.session,session);
  await command({op:'audioStop'});
});

test('old imported single-frame artwork plays its stored frame, can be recolored and restored without modifying the poster or pixels',async t=>{
  const {s,command,wire}=await fixture(t);
  const poster=blank();
  const legacy={id:'one-frame-legacy',name:'Saved single frame',colors:poster,
    animation:{effect:'frames',brightness:68,hueShift:41,speed:4,loop:false,frames:[{duration:200,colors:base}]}};
  await command({op:'importScenes',scenes:[legacy]});
  for(const appearance of [{},custom,{}]){
    const animation={...legacy.animation,...appearance};
    await command({op:'play',colors:poster,animation});
    const native=renderAnimation(poster,animation,0);
    assert.ok(native.some(c=>c!=='#000000'));
    assert.deepEqual(await wire(),native);
    await command({op:'restore'});
  }
  const scene=(await s.state()).scenes.find(item=>item.name===legacy.name);
  assert.deepEqual(scene.colors,poster);
  assert.deepEqual(scene.animation.frames[0].colors,base);
  assert.equal(scene.animation.hueShift,41);
});
