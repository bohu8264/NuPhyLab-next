import test from "node:test";
import assert from "node:assert/strict";
import { createPresets } from "../shared/presets.mjs";
import { layout } from "../shared/layout.mjs";
import { fakeService, until } from "./helpers/fake-service.mjs";

test("every built-in preset can be sent, paused and saved through the real service", async t => {
  const service = await fakeService(t);
  await service.command({ op: "settings", settings: { brightness: 100, codexEnabled: false, quotaSideEnabled: false } });
  for (const preset of createPresets(layout)) {
    const scene = { name: preset.name, colors: preset.colors, animation: preset.animation,
      ...(preset.trigger?{trigger:preset.trigger}:{}), ...(preset.audio?{audio:preset.audio}:{}) };
    const saved = await service.command({ op: "saveScene", scene });
    assert.equal(saved.ok, true, preset.id);
    assert.notEqual(saved.result.savedScene.id, preset.id, "built-ins must save as independent user scenes");
    assert.equal(saved.result.savedScene.animation.effect, preset.animation.effect);
    if (preset.animation.frames)
      assert.equal(saved.result.savedScene.animation.frames.length, preset.animation.frames.length);
    if (scene.audio) {
      await service.command({op:'audioInventory', systemSupported:true, devices:[], microphonePermission:true});
      assert.deepEqual(saved.result.savedScene.audio,scene.audio);
      await service.command({op:'settings',settings:{audio:scene.audio}});
      assert.equal((await service.command({op:'audioStart'})).ok,true,preset.id);
      const {audio} = await service.state();
      for (let i=0;i<4;i++) await service.command({op:'audioPacket',session:audio.session,status:'listening',rms:.7,bands:[.8,.7,.5,.35,.25,.2,.1,.05]});
      await until(service.state,state=>state.playback.mode==='audio' && state.colors.some(c=>c!=='#000000'),preset.id);
      assert.equal((await service.command({op:'audioStop'})).ok,true);
      continue;
    }
    const before = (await service.state()).playback.framesSent;
    const result = await service.command({
      op: scene.trigger?'triggerArm':"play",
      colors: scene.colors,
      animation: scene.animation,
      ...(scene.trigger?{trigger:scene.trigger}:{}),
    });
    assert.equal(result.ok, true, preset.id);
    if(scene.trigger){
      assert.deepEqual(saved.result.savedScene.trigger,scene.trigger);
      const waiting = await service.state();
      assert.equal(waiting.trigger.armed,true);
      if (scene.trigger.effect === 'prism-chase') {
        const count = waiting.colors.filter(color => color !== '#000000').length;
        assert.ok(count >= 5 && count <= 8);
        assert.equal((await service.command({op:'triggerFire'})).ok,true);
        const moved = await service.state();
        assert.equal(moved.colors.filter((color,i) => color !== waiting.colors[i]).length,2);
        assert.equal((await service.command({op:'triggerFire'})).ok,true);
        assert.equal((await service.state()).trigger.activeWaves,1);
      } else {
        assert.ok(waiting.colors.every(color=>color==='#000000'));
        await service.command({op:'triggerFire',code:'KeyG'});
      }
      await until(service.state,state=>state.colors.some(color=>color!=='#000000'),'typing preset did not react');
      await until(service.state,state=>!state.trigger.flashing,'typing tail did not finish');
      assert.equal((await service.state()).trigger.armed,true,'tail completion keeps listening');
    } else if (preset.animation.effect !== "static") {
      await until(service.state, state => state.playback.framesSent >= before + 3, `${preset.id} did not advance`);
      assert.equal((await service.command({ op: "pause" })).ok, true);
      assert.equal((await service.state()).playback.playing, false);
    }
    assert.equal((await service.state()).colors[83], "#000000", preset.id);
    assert.equal((await service.command({ op: "stop" })).ok, true);
    assert.equal((await service.state()).device.armed, false);
  }
  const state = await service.state();
  assert.equal(state.scenes.length, createPresets(layout).length);
  assert.equal(new Set(state.scenes.map(scene => scene.id)).size, state.scenes.length);
});
