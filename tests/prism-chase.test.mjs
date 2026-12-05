import test from 'node:test';
import assert from 'node:assert/strict';
import {KEYBOARD_MODEL_IDS} from '../shared/keyboard-models.mjs';
import {getLayoutForModel} from '../shared/layout.mjs';
import {createTypingEffect, keyLightInputs, triggerPlaybackConfig, validateTrigger} from '../shared/trigger.mjs';
import {PrismChase, PRISM_CHASE, prismChaseThumbnail} from '../shared/prism-chase.mjs';
import {fakeService, until} from './helpers/fake-service.mjs';

const black = '#000000';
const nativeCodes = new Map(keyLightInputs.map(key => [key.code, key.keyCode]));
const lit = (keys, frame) => keys.filter(key => frame[key.index] !== black);
const chaseConfig = validateTrigger({effect:PRISM_CHASE.id});

for (const model of KEYBOARD_MODEL_IDS) {
  test('Prism Chase moves one light, then plays the original Prism Relay from the second hit on '+model, () => {
    const keys = getLayoutForModel(model);
    // Exercise each possible deal size, alternating hits on old and new targets.
    for (const [i, sample] of [.04,.26,.65,.98].entries()) {
      const chase = new PrismChase(keys, () => sample);
      const original = chase.render(0);
      const targets = lit(keys, original);
      assert.equal(targets.length, 5+i);
      assert.ok(targets.every(key => nativeCodes.has(key.code)));
      assert.equal(chase.fire(keys.find(key => !targets.includes(key)).code, 5), false);
      assert.deepEqual(chase.render(5_000), original, 'an idle round does not advance');
      const first = targets[1];
      assert.equal(chase.fire(first.code, 5_010), true);
      const moved = chase.render(5_010);
      const added = lit(keys, moved).filter(key => !targets.includes(key));
      assert.equal(added.length, 1);
      assert.equal(moved[first.index], black);
      assert.equal(moved[added[0].index], original[first.index]);
      assert.equal(moved.filter((value,index) => value !== original[index]).length, 2);
      assert.equal(chase.activeWaves, 0);
      assert.equal(chase.fire(first.code, 5_020), false, 'a repeated hit on the extinguished key is a miss');
      const second = i % 2 ? added[0] : targets[2];
      const relay = createTypingEffect(keys, 'prism-relay');
      assert.ok(chase.fire(second.code, 5_030));
      assert.ok(relay.fire(second.code, 5_030));
      assert.deepEqual(lit(keys, chase.render(5_030)), [second]);
      assert.equal(chase.fire(targets[0].code, 5_040), false, 'the beam is not a target');
      for (let age = 0; age < 1_800; age += 17) {
        const frame = relay.render(5_030 + age);
        const actual = chase.render(5_030 + age);
        if (!relay.activeWaves) {
          assert.equal(lit(keys,actual).length, 5+i);
          break;
        }
        assert.deepEqual(actual, frame, 'beam differs at age '+age);
      }
      assert.equal(chase.activeWaves, 0);
      assert.ok(chase.fire(chase.suggestedKey, 8_000));
      assert.equal(chase.activeWaves, 0, 'new round must start with a move');
    }
  });
}

test('Prism Chase covers are stable and edited colors, speed and artwork brightness apply in both phases', () => {
  const keys = getLayoutForModel('air75-v3');
  for (const changes of [
    {colorMode:'single',color:'#dc1210',speed:8},
    {colorMode:'colorful',palette:['#000000','#3660e0','#40a066'],speed:2},
  ]) {
    const config = triggerPlaybackConfig({...chaseConfig,...changes},{brightness:65});
    assert.deepEqual(prismChaseThumbnail(keys,config),prismChaseThumbnail(keys,config));
    const engine = new PrismChase(keys, () => .5);
    const frame = engine.render(0, config), targets = lit(keys, frame);
    assert.equal(targets.length,7,'dark palette stops must not hide the target');
    const colors = new Set(targets.map(key => frame[key.index]));
    assert.deepEqual(colors,new Set(changes.colorMode==='single' ? ['#8f0c0a'] : ['#233e92','#2a6842']));
    engine.fire(targets[0].code,1);
    engine.fire(targets[1].code,2);
    const relay = createTypingEffect(keys,'prism-relay');
    relay.fire(targets[1].code,2);
    for(const now of [2,60,196,353])assert.deepEqual(engine.render(now,config),relay.render(now,config));
    engine.clear();
    assert.ok(engine.render(0,{...config,brightness:0}).every(color=>color===black));
    assert.equal(engine.activeWaves,0);
    assert.ok(engine.fire(engine.suggestedKey,10));
    assert.equal(engine.activeWaves,0);
  }
});

test('Prism Chase sends its opening targets, accepts native hits and releases USB output on stop', async t => {
  const service = await fakeService(t,{outputIdentity:{transport:'USB',protocolReady:true},recordVisibleWrites:true});
  const command = async body => {
    const response = await service.command(body);
    assert.equal(response.ok,true,JSON.stringify(response));
    return response.result;
  };
  await command({op:'settings',settings:{brightness:100,codexEnabled:false,claudeEnabled:false,quotaSideEnabled:false,lightDurationMs:0,lightIdleMs:0}});
  const start = await service.state(), keys = start.layout;
  const litKeys = state => lit(keys,state.colors);
  await command({op:'triggerArm',colors:start.colors.map(()=>black),trigger:{...chaseConfig,speed:2}});
  const initial = await service.state(), targets = litKeys(initial);
  assert.ok(targets.length>=5 && targets.length<=8);
  assert.equal(initial.trigger.monitor,'global');
  const miss = keys.find(key => !targets.includes(key) && nativeCodes.has(key.code));
  await command({op:'triggerFire', code:miss.code});
  assert.deepEqual((await service.state()).colors, initial.colors);
  await service.configure({trigger:1,triggerKeyCode:nativeCodes.get(targets[0].code)});
  const moved = await until(service.state,s=>s.colors[targets[0].index]===black,'first native hit did not move');
  assert.equal(litKeys(moved).length, targets.length);
  assert.equal(moved.colors.filter((color,i)=>color!==initial.colors[i]).length,2);
  const next = litKeys(moved).find(key => !targets.includes(key));
  await service.configure({trigger:2,triggerKeyCode:nativeCodes.get(next.code)});
  await until(service.state,s=>s.trigger.activeWaves===1,'second native hit did not start the relay');
  await until(service.state,s=>s.trigger.activeWaves===0 && litKeys(s).length>=5,'next round did not appear',6_000);
  const wire = (await service.operations()).filter(op=>op.event==='simulatedVisibleWrite' && op.operation==='paint');
  assert.ok(wire.some(op=>lit(keys,op.colors).map(key=>key.code).join()===next.code),'USB must start the beam on the actual second key');
  await command({op:'triggerStop'});
  const stopped = await service.state();
  assert.equal(stopped.trigger.armed,false);
  assert.equal(stopped.trigger.monitor,'off');
  assert.ok(stopped.colors.every(color=>color===black));
});
