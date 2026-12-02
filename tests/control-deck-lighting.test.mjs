import test from 'node:test';
import assert from 'node:assert/strict';
import {DeckKeyLights} from '../server/deck-key-lights.mjs';
import {getLayoutForModel, blank} from '../shared/layout.mjs';
import {fakeService, until} from './helpers/fake-service.mjs';

test('Control Deck only paints the matching physical key without mutating the underlying artwork', () => {
  for (const model of ['air75-v3','kick75','air100-v3']) {
    const layout=getLayoutForModel(model),base=blank(model).fill('#142337');
    const key=layout.find(k=>k.code==='KeyA'),s=new DeckKeyLights();
    s.receive({serial:2,rows:[{keyCode:0,color:'#ee4433',pulse:false}]},'session',0);
    const out=s.render(base,layout,'session',20);
    assert.deepEqual(out,base.map((color,i)=>i===key.index?'#ee4433':color));
    assert.equal(s.render(base,layout,'other-session',30),base);
    s.receive({serial:1,rows:[]},'session',40);
    assert.deepEqual(s.render(base,layout,'session',45),out);
    assert.equal(s.render(base,layout,'session',3201),base);
    assert.equal(s.needsFrame(3202),false);
    assert.throws(()=>s.receive({serial:3,rows:[{keyCode:200,color:'#ffffff',pulse:false}]},'session'));
  }
});

test('Control Deck status lights use an already-owned simulated USB canvas and restore the work', async t => {
  const service=await fakeService(t,{}), command=async req=>{
    const result=await service.command(req);assert.equal(result.ok,true,JSON.stringify(result));return result;
  };
  await command({op:'settings',settings:{sidebarFeatures:['studio','control-deck']}});
  await command({op:'settings',settings:{codexEnabled:false,claudeEnabled:false,brightness:100,lightDurationMs:0,lightIdleMs:0,quotaSideEnabled:false}});
  const initial=await service.state(),base=Array(initial.colors.length).fill('#102030');
  await command({op:'preview',colors:base});
  const s=await service.state(),payload={op:'controlDeckLights',modelId:s.device.modelId,connectionSessionId:s.device.connectionSessionId,serial:1,rows:[{keyCode:0,color:'#dc321f',pulse:false}]};
  assert.ok(s.device.armed);assert.equal((await service.command({...payload,connectionSessionId:'stale'})).ok,false);
  await command(payload);
  const index=s.layout.find(k=>k.code==='KeyA').index;
  const lit=await until(service.state, s=>s.colors[index]==='#dc321f','The overlay did not reach simulated USB output');
  assert.deepEqual(lit.colors,base.map((c,i)=>i===index?'#dc321f':c));
  await command({...payload,rows:[],serial:2});
  await until(service.state,s=>s.colors.every(c=>c==='#102030'),'Underlying artwork was not restored');
  await command({op:'restore'});
  const before=(await service.operations()).filter(x=>x.op==='arm').length;
  assert.equal((await service.command({...payload,serial:3})).ok,false);
  assert.equal((await service.operations()).filter(x=>x.op==='arm').length,before);
});
