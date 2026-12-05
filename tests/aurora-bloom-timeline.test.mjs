import test from 'node:test';
import assert from 'node:assert/strict';
import {KEYBOARD_MODEL_IDS} from '../shared/keyboard-models.mjs';
import {blank, getLayoutModel, setLayoutModel} from '../shared/layout.mjs';
import {AuroraBloom} from '../shared/aurora-bloom.mjs';
import {TriggerEffect} from '../server/trigger.mjs';

const level = color => Math.max(...[1, 3, 5].map(offset => parseInt(color.slice(offset, offset + 2), 16)));
const visible = levels => levels.flatMap((value, index) => value >= 16 ? [index] : []);
const xCenter = key => key.x + key.w / 2;
const yCenter = key => key.y + (key.h ?? 1) / 2;

function lightRadius(keys, origin, levels) {
  // Mean physical distance of light from the press. This catches a frozen
  // halo fading in place even when the same discrete LEDs remain visible.
  const weighted = keys.reduce((sum, key) => sum + levels[key.index] *
    Math.hypot(xCenter(key) - xCenter(origin), yCenter(key) - yCenter(origin)), 0);
  return weighted / levels.reduce((sum, value) => sum + value, 0);
}

for (const model of KEYBOARD_MODEL_IDS) {
  test(`${model} Aurora starts on the pressed key, expands and immediately draws back in both playback paths`, t => {
    const previous = getLayoutModel();
    t.after(() => setLayoutModel(previous));
    const keys = setLayoutModel(model);
    const origins = keys.filter(key => ['Space', 'F4', 'Escape', 'KeyJ', 'NumpadEnter'].includes(key.code));
    for (let speed = 1; speed <= 10; speed++) {
      const config = {effect: 'aurora-bloom', speed};
      for (const origin of origins) {
        const label = `${model} ${origin.code} speed ${speed}`;
        const preview = new AuroraBloom(keys);
        const device = new TriggerEffect();
        device.start(blank(), config);
        preview.fire(origin.code, 0);
        assert.ok(device.fire(0, origin.code));
        const atTime = now => {
          const colors = preview.render(now, config);
          assert.deepEqual(device.render(now), colors, `${label} playback at ${now} ms`);
          return colors.map(level);
        };
        const at = phase => atTime(phase * 4 / speed);
        assert.deepEqual(visible(at(35)), [origin.index], label);
        const early = at(100);
        assert.equal(early.indexOf(Math.max(...early)), origin.index, label);
        if (origin.code === 'F4') {
          const digit = early[keys.find(key => key.code === 'Digit4').index];
          assert.ok(digit > 0 && digit < early[origin.index], label);
          assert.equal(early[keys.find(key => key.code === 'KeyR').index], 0, label);
          for (const milliseconds of [35, 100]) {
            const frame = preview.render(milliseconds, config).map(level);
            assert.ok(frame.every((value, i) => i === origin.index || value < frame[origin.index]), label);
          }
        }
        if (origin.code === 'Space') {
          const sameRow = keys.filter(key => Math.abs(key.y - origin.y) < 0.3).sort((a, b) => a.x - b.x);
          const i = sameRow.indexOf(origin);
          assert.ok(early[sameRow[i - 1].index] >= 16 && early[sameRow[i + 1].index] >= 16, label);
        }
        const peak = at(300);
        assert.ok(visible(peak).length > visible(early).length, label);
        let previousFrame = peak;
        for (const phase of [333, 400, 550, 750, 900, 1050, 1100]) {
          const current = at(phase);
          // Each subsequent sample retracts geometrically, with no fresh outer lights.
          const previousRadius = lightRadius(keys, origin, previousFrame);
          const radius = lightRadius(keys, origin, current);
          assert.ok(previousRadius === 0 ? radius === 0 : radius < previousRadius, `${label} radius at ${phase}`);
          assert.ok(visible(current).every(index => previousFrame[index] >= 16), label);
          previousFrame = current;
        }
        assert.ok(previousFrame.filter(value => value > 0).length > 1, label);
        const releaseStart = 1100 * 4 / speed;
        let firstSolo, firstDark, soloSamples = 0;
        for (let elapsed = 4; elapsed <= 124; elapsed += 4) {
          const frame = atTime(releaseStart + elapsed);
          const lit = frame.flatMap((value, i) => value > 0 ? [i] : []);
          assert.ok(lit.every(i => previousFrame[i] > 0), label);
          assert.ok(frame[origin.index] <= previousFrame[origin.index], label);
          if (lit.length === 1) {
            assert.equal(lit[0], origin.index, label);
            firstSolo ??= elapsed;
            soloSamples++;
          } else if (lit.length === 0) {
            firstDark ??= elapsed;
          }
          previousFrame = frame;
        }
        assert.ok(soloSamples >= 2, `${label} smooth fade of the final LED`);
        assert.ok(firstDark - firstSolo <= 100, `${label} final LED lingered`);
        assert.equal(device.snapshot().activeWaves, 0, label);
      }
    }
  });
}
