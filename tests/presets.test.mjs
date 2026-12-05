import test from "node:test";
import assert from "node:assert/strict";
import heartKeys from "../shared/heart-keys.json" with { type: "json" };
import { KEYBOARD_MODEL_IDS, getKeyboardProfile } from "../shared/keyboard-models.mjs";
import { layout, getLayoutForModel } from "../shared/layout.mjs";
import {KEY_EFFECT_PRESETS} from '../shared/key-effects.mjs';
import {AUDIO_EFFECTS} from '../shared/audio-effects.mjs';
import {createAudioPreview} from '../shared/audio-preview.mjs';
import {createTypingEffect} from '../shared/trigger.mjs';
import { createPresets, heartColors, lightingPresetKind } from "../shared/presets.mjs";
import { validateAnimation, validateScene } from "../server/storage.mjs";
import { renderAnimation } from "../shared/render-animation.mjs";
import {AuroraBloom, AURORA_BLOOM_DURATION_MS, MAX_AURORA_BLOOMS} from '../shared/aurora-bloom.mjs';

const lit = (colors) => colors.map((color, index) => color !== "#000000" ? index : -1).filter((index) => index >= 0);
const holidays = ["santa-hat", "candy-cane", "christmas-tree", "christmas-stocking", "gift-box", "christmas-bell"];
const choreographies = ["tidal-arc", "star-ferry", "ink-passage"];
const retired = ["comet", "rain", "scan"];

test("curated catalog animates every preset and preserves the chosen heart shape", () => {
  const presets = createPresets(layout);
  assert.deepEqual(presets.map(p => p.id), ["heart", "star", "butterfly", ...holidays, "aurora-bloom", "bad-apple-silhouette", "typing-cross", ...choreographies,
    ...KEY_EFFECT_PRESETS.map(p=>p.id), 'prism-chase', ...AUDIO_EFFECTS.map(p=>'audio-'+p.id)]);
  assert.equal(new Set(presets.map((preset) => preset.id)).size, presets.length);
  assert.equal(presets[0].id, "heart");
  assert.equal(presets[0].name, "一颗小心意");
  assert.deepEqual(new Set(presets.find(p => p.id === "star").colors), new Set(["#000000", "#dc9b1f"]));
  assert.equal(presets.find(p => p.id === "bad-apple-silhouette").name, "Bad Apple");
  assert.ok(!presets.some(preset => ["blank", "diamond", "bowtie", ...retired].includes(preset.id)));
  assert.equal(presets.filter((preset) => preset.category === "pattern").length, 9);
  for (const [kind,count] of [['normal',13], ['trigger',12], ['audio',14]])
    assert.equal(presets.filter(p => lightingPresetKind(p) === kind).length, count);
  assert.deepEqual(lit(presets[0].colors).map((index) => layout.find((key) => key.index === index).code).sort(), [...heartKeys].sort());
  assert.equal(lit(presets[0].colors).length, 19);
  assert.ok(lit(presets[0].colors).every((index) => presets[0].colors[index] === "#dc1210"));
  assert.equal(presets[0].animation.effect, "pulse");
  assert.equal(presets[0].animation.frames.length, 0);
  assert.deepEqual(heartColors(layout, "#ff1122").filter((color) => color !== "#000000"), Array(19).fill("#ff1122"));
  assert.ok(!JSON.stringify(presets).includes("rainbow"));
  for (const preset of presets) {
    const reactive = createTypingEffect(layout,preset.trigger?.effect);
    const audio = preset.audio && createAudioPreview(layout,preset.audio);
    if(preset.trigger?.effect === 'prism-chase'){
      assert.ok(lit(reactive.render(0,preset.trigger)).length >= 5);
      assert.ok(reactive.fire(reactive.suggestedKey,0));
      assert.ok(reactive.fire(reactive.suggestedKey,0));
    }else if(reactive){
      assert.ok(reactive.render(0,preset.trigger).every(color=>color==='#000000'),'typing preset must wait for input');
      reactive.fire('KeyG',0);
    }
    const frames = Array.from({ length: 100 }, (_, i) => reactive?reactive.render(i*8,preset.trigger):audio?audio.render(i*50):renderAnimation(preset.colors, preset.animation, i * 80));
    assert.ok(new Set(frames.map(JSON.stringify)).size >= 16, `${preset.id}: playback must visibly change`);
  }
  const heart = presets[0];
  const period = 2 * Math.PI / (heart.animation.speed * 0.9) * 1000;
  assert.ok(period >= 3000 && period <= 5000, "heart should breathe slowly");
  for (const at of [0, period / 4, period / 2, period])
    assert.deepEqual(lit(renderAnimation(heart.colors, heart.animation, at)), lit(heart.colors), "breathing must not move or expand the heart");
  assert.deepEqual(renderAnimation(heart.colors, heart.animation, period / 2), heart.colors);
  assert.deepEqual(renderAnimation(heart.colors, heart.animation, 0), renderAnimation(heart.colors, heart.animation, period));
});

test("all preset colors and editable frames round-trip through scene storage", () => {
  const knownIndices = new Set(layout.map((key) => key.index));
  for (const preset of createPresets(layout)) {
    assert.deepEqual(validateAnimation(preset.animation), preset.animation);
    const stored = validateScene(JSON.parse(JSON.stringify(preset)));
    assert.deepEqual(stored.colors, preset.colors);
    assert.deepEqual(stored.audio, preset.audio);
    assert.equal(lightingPresetKind(stored),lightingPresetKind(preset));
    assert.deepEqual(stored.animation, preset.animation);
    for (const colors of [preset.colors, ...preset.animation.frames.map((frame) => frame.colors)]) {
      assert.equal(colors.length, 84, preset.id);
      assert.ok(colors.every((color) => /^#[0-9a-f]{6}$/.test(color)), preset.id);
      for (let index = 0; index < colors.length; index++)
        if (!knownIndices.has(index)) assert.equal(colors[index], "#000000", `${preset.id}: phantom LED ${index}`);
    }
    if (preset.id === "blank") assert.equal(lit(preset.colors).length, 0);
    else assert.ok(lit(preset.colors).length >= 3, `${preset.id} has an empty preview`);
    if (preset.animation.effect === "frames") {
      assert.ok(preset.animation.frames.length >= 16 && preset.animation.frames.length <= 40);
      assert.ok(preset.animation.frames.every((frame) => frame.duration >= 80));
      assert.ok(new Set(preset.animation.frames.map((frame) => JSON.stringify(frame.colors))).size >= 16, `${preset.id} does not animate`);
    }
    assert.ok(preset.animation.speed >= 1 && preset.animation.speed <= 10);
    assert.equal(preset.animation.loop, true);
  }
});

test("catalog creation is deterministic, never aliases editable arrays, and respects a sparse physical key map", () => {
  const first = createPresets(layout);
  const second = createPresets(layout);
  assert.deepEqual(first, second);
  const allArrays = first.flatMap((preset) => [preset.colors, preset.animation.frames, ...preset.animation.frames.map((frame) => frame.colors)]);
  assert.equal(new Set(allArrays).size, allArrays.length);
  const silhouette = first.find(preset => preset.id === "bad-apple-silhouette");
  const untouched = structuredClone(second);
  first[0].colors.fill("#ffffff");
  silhouette.colors.fill("#ffffff");
  silhouette.animation.frames[0].colors.fill("#ffffff");
  silhouette.animation.frames[1].duration = 800;
  assert.deepEqual(second, untouched);
  assert.notDeepEqual(silhouette.animation.frames[1].colors, silhouette.animation.frames[0].colors);

  const sparseKeys = layout.filter((key) => key.index % 3 === 0);
  const sparseIndices = new Set(sparseKeys.map((key) => key.index));
  for (const preset of createPresets(sparseKeys))
    for (const colors of [preset.colors, ...preset.animation.frames.map((frame) => frame.colors)])
      for (let index = 0; index < 84; index++)
        if (!sparseIndices.has(index)) assert.equal(colors[index], "#000000");
});

test("community drawings preserve their photographed landmarks and compact layouts keep the top details", () => {
  for (const model of KEYBOARD_MODEL_IDS) {
    const keys = getLayoutForModel(model), profile = getKeyboardProfile(model);
    const catalog = createPresets(keys);
    const index = code => keys.find(key => key.code === code).index;
    const compact = !profile.functionRow;
    const landmarks = {
      "santa-hat": [[compact ? "Digit7" : "F7", "#ef304c"], [compact ? "KeyC" : "KeyD", "#fff4e4"], [compact ? "Digit9" : "F9", "#fff4e4"]],
      "candy-cane": [["Digit3", "#ef304c"], ["Digit5", "#fff4e4"], ["BracketRight", "#fff4e4"], ["Semicolon", "#ef304c"]],
      "christmas-tree": [[compact ? "Digit6" : "F6", "#ffbf48"], ["KeyT", "#29bc68"], ["KeyM", "#ef304c"], ["Space", "#95652d"]],
      "christmas-stocking": [["Digit8", "#fff4e4"], ["KeyI", "#ef304c"], ["KeyH", "#ef304c"], ["KeyN", "#ef304c"]],
      "gift-box": [[compact ? "Digit4" : "F5", "#ffbf48"], [compact ? "KeyT" : "Digit6", "#ffbf48"], ["KeyG", "#ffbf48"], [compact ? "KeyM" : "Comma", "#ef304c"]],
      "christmas-bell": [[compact ? "Digit5" : "F5", "#ef304c"], ["KeyR", "#ffbf48"], ["KeyD", "#ffbf48"], ["KeyN", "#fff0ca"]],
    };
    const used = new Set(keys.map(key => key.index));
    for (const preset of catalog.filter(p => holidays.includes(p.id) || p.id === "bad-apple-silhouette")) {
      const copy = validateScene({...preset, modelId: model});
      assert.deepEqual(copy.animation, preset.animation, model);
      for (const colors of [preset.colors, ...preset.animation.frames.map(frame => frame.colors)]) {
        assert.equal(colors.length, profile.canvasCount);
        for (let i = 0; i < colors.length; i++) if (!used.has(i)) assert.equal(colors[i], "#000000", model);
      }
      if (!landmarks[preset.id]) continue;
      for (const [code, color] of landmarks[preset.id]) assert.equal(preset.colors[index(code)], color, model + " " + preset.id + " " + code);
      const bg = preset.colors[index("Escape")];
      for (const {colors} of preset.animation.frames) {
        assert.ok(keys.every(key => (preset.colors[key.index] === bg) === (colors[key.index] === bg)), "glints must keep the drawing in place");
        assert.ok(keys.filter(key => key.code.startsWith("Numpad")).every(key => colors[key.index] === bg));
      }
    }
  }
});

test("choreographed loops follow the physical rows and keep their direction and timing on every layout", () => {
  const level = color => Math.max(...[1, 3, 5].map(i => parseInt(color.slice(i, i + 2), 16)));
  for (const modelId of KEYBOARD_MODEL_IDS) {
    const keys = getLayoutForModel(modelId);
    const centres = keys.map(key => key.x + key.w / 2);
    const top = Math.min(...keys.map(key => key.y));
    const topRow = keys.filter(key => key.y === top);
    const used = new Set(keys.map(key => key.index));
    const catalog = createPresets(keys);
    const [tide, stars, ink] = choreographies.map(id => catalog.find(p => p.id === id));
    for (const preset of [tide, stars, ink]) {
      const {colors, animation} = validateScene({...preset, modelId});
      const duration = animation.frames.reduce((ms, frame) => ms + frame.duration, 0);
      assert.deepEqual(renderAnimation(colors, animation, duration, keys), animation.frames[0].colors, modelId);
      for (const frame of animation.frames) {
        assert.equal(frame.colors.length, getKeyboardProfile(modelId).canvasCount, modelId);
        assert.ok(frame.colors.every((value, index) => used.has(index) || value === "#000000"), modelId);
      }
    }
    const span = frame => topRow.filter(key => level(tide.animation.frames[frame].colors[key.index]) >= 64).length;
    assert.ok(span(7) < span(11) && span(11) < span(20) && span(20) === topRow.length, modelId);
    assert.ok(span(20) > span(29) && span(29) > span(33), modelId);
    const centreOfLight = frame => {
      const levels = keys.map(key => level(stars.animation.frames[frame].colors[key.index]));
      const sum = levels.reduce((total, value) => total + value, 0);
      return centres.reduce((total, x, i) => total + x * levels[i], 0) / sum;
    };
    assert.ok(centreOfLight(9) < centreOfLight(17), modelId);
    assert.ok(centreOfLight(27) > centreOfLight(31) && centreOfLight(31) > centreOfLight(34), modelId);
    // The ribbon crosses the loop boundary at the same speed as neighbouring frames.
    const frames = ink.animation.frames;
    const difference = (a, b) => a.colors.reduce((sum, value, i) => sum + Math.abs(level(value) - level(b.colors[i])), 0);
    const steps = frames.slice(1).map((frame, i) => difference(frame, frames[i]));
    const seam = difference(frames[0], frames.at(-1));
    assert.ok(seam > 0 && seam < 1.15 * Math.max(...steps), modelId);
  }
});

test("silhouette casts the apple, holds its close-up, sweeps to the negative, then loops on tall and compact boards", () => {
  for (const model of ["air75-v3", "air65-v3"]) {
    const keys = getLayoutForModel(model);
    const {colors, animation} = createPresets(keys).find(p => p.id === "bad-apple-silhouette");
    const {frames} = animation;
    const duration = frames.reduce((total, frame) => total + frame.duration, 0);
    const closeup = frames.findIndex(frame => JSON.stringify(frame.colors) === JSON.stringify(colors));
    assert.ok(closeup > 5);
    assert.deepEqual(renderAnimation(colors, animation, duration, keys), frames[0].colors);
    assert.ok(frames.every(frame => frame.colors.every(rgb => rgb.slice(1,3) === rgb.slice(3,5) && rgb.slice(3,5) === rgb.slice(5))));
    const pixel = (frame, code) => parseInt(frame.colors[keys.find(k => k.code === code).index].slice(1,3), 16);
    const negative = frames.findIndex((frame, i) => i > closeup && pixel(frame, "Digit1") === 242 && pixel(frame, "Equal") === 242 && pixel(frame, "KeyJ") === 0);
    assert.ok(negative > closeup + 3);
    assert.ok(frames.slice(closeup, negative).some(frame => pixel(frame, "Digit1") === 242 && pixel(frame, "Equal") === 0));
    assert.ok(frames.every(frame => pixel(frame, "Space") === 0 && pixel(frame, "ArrowLeft") === 0));
    assert.ok(new Set(frames.map(f => JSON.stringify(f.colors))).size >= 20);
  }
});

test("aurora blooms blue to green from the chosen key and returns to black on every keyboard", () => {
  const channels = hex => [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16));
  for (const modelId of KEYBOARD_MODEL_IDS) {
    const keys = getLayoutForModel(modelId);
    const preset = createPresets(keys).find(p => p.id === "aurora-bloom");
    const { colors, animation, trigger } = validateScene({...preset, modelId});
    assert.equal(trigger.effect, "aurora-bloom", modelId);
    assert.equal(animation.frames.length, 0, modelId);
    assert.equal(colors.length, getKeyboardProfile(modelId).canvasCount, modelId);
    const bloom = new AuroraBloom(keys);
    const at = ms => bloom.render(ms, trigger);
    const pixel = (frame, code) => channels(frame[keys.find(key => key.code === code).index]);
    assert.deepEqual(lit(at(0)), [], modelId);
    assert.equal(bloom.fire("NotAKey", 0), false);
    assert.equal(bloom.fire("KeyJ", 0), true);
    const early = at(160);
    const [, earlyGreen, earlyBlue] = pixel(early, "KeyJ");
    const peak = at(300);
    const [, peakGreen, peakBlue] = pixel(peak, "KeyJ");
    const [edgeRed, edgeGreen, edgeBlue] = pixel(peak, "KeyD");
    const [, lateGreen, lateBlue] = pixel(at(1120), "KeyJ");
    assert.ok(earlyBlue > earlyGreen && peakGreen > peakBlue && lateBlue > lateGreen, modelId);
    assert.ok(edgeBlue > edgeRed && edgeRed > edgeGreen && edgeBlue < peakBlue, modelId);
    assert.ok(lit(early).length < lit(peak).length, modelId);
    assert.deepEqual(lit(at(AURORA_BLOOM_DURATION_MS)), [], modelId);
    assert.equal(bloom.activeWaves, 0, modelId);
    const farKey = keys.some(key => key.code === "Numpad5") ? "Numpad5" : "Escape";
    bloom.fire(farKey, 2000);
    assert.ok(pixel(at(2180), farKey).some(value => value > 0), modelId);
    assert.deepEqual(pixel(at(2180), "KeyJ"), [0, 0, 0], modelId);
    const used = new Set(keys.map(key => key.index));
    assert.ok(lit(at(2480)).every(index => used.has(index)), modelId);
  }
});

test("aurora keeps independent overlapping waves and bounds fast successive input", () => {
  const bloom = new AuroraBloom(layout);
  const at = code => layout.find(key => key.code === code).index;
  bloom.fire("KeyA", 0);
  bloom.fire("KeyL", 80);
  const full = bloom.render(480);
  const half = bloom.render(480, {brightness:50});
  assert.ok([at("KeyA"), at("KeyL")].every(index => full[index] !== "#000000" && half[index] !== full[index]));
  assert.deepEqual(lit(bloom.render(480, {brightness:0})), []);
  assert.equal(bloom.activeWaves, 2);
  for (let i = 0; i < 100; i++) bloom.fire("KeyF", 600 + i);
  assert.equal(bloom.activeWaves, MAX_AURORA_BLOOMS);
  bloom.clear();
  assert.deepEqual(lit(bloom.render(800)), []);
});

test("a press during Aurora's final fade gets its own full bloom", () => {
  for (const nextKey of ["F4", "Space"]) {
    for (const config of [{}, {colorMode:"single", color:"#ff3030", brightness:50},
                          {colorMode:"colorful", palette:["#30ff80","#7050ff"]}]) {
      const old = new AuroraBloom(layout), next = new AuroraBloom(layout), both = new AuroraBloom(layout);
      old.fire("F4", 0);
      both.fire("F4", 0);
      next.fire(nextKey, 1175);
      both.fire(nextKey, 1175);
      assert.ok(lit(old.render(1175, config)).length > 0);
      assert.deepEqual(both.render(1175, config), old.render(1175, config));
      assert.equal(both.activeWaves, 2);
      for (const time of [1220, 1475, 2280]) {
        const expected = next.render(time, config);
        assert.ok(lit(expected).length > 0, nextKey);
        assert.deepEqual(both.render(time, config), expected, nextKey);
        assert.equal(both.activeWaves, 1);
      }
      assert.deepEqual(lit(both.render(2395, config)), []);
      assert.equal(both.activeWaves, 0);
    }
  }
});

test('portable audio scenes cannot change the input source or combine independent triggers',()=> {
  const audioScene = createPresets(layout).find(p=>p.audio);
  for(const invalid of [null, {...audioScene.audio,effect:'unknown'}, {...audioScene.audio,color:'#no'},
      {...audioScene.audio,colorMode:'invalid'}, {...audioScene.audio,source:'microphone'},
      {...audioScene.audio,noiseFloor:.2}])
    assert.throws(()=>validateScene({...audioScene,audio:invalid}),/声音律动设置/);
  assert.throws(()=>validateScene({...audioScene,trigger:{code:'Space',count:3,intervalMs:600}}),/一种互动/);
  assert.equal(lightingPresetKind({trigger:{code:'Space',count:3,intervalMs:600}}),'trigger');
});
