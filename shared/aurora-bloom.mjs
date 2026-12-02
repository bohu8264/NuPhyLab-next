import {canvasCountForLayout} from './keyboard-models.mjs';

export const AURORA_BLOOM_DURATION_MS = 1800;
export const MAX_AURORA_BLOOMS = 32;
const peakMs = 300;

const black = '#000000';
const teal = [4, 200, 229];
const green = [64, 237, 144];
const cyan = [5, 219, 255];
const violet = [101, 90, 244];
const mix = (a, b, amount) => a + (b - a) * amount;

function ease(start, end, value) {
  const t = Math.min(1, Math.max(0, (value - start) / (end - start)));
  return t * t * (3 - 2 * t);
}

export class AuroraBloom {
  constructor(keys) {
    this.canvasCount = canvasCountForLayout(keys);
    this.keys = keys.map(({index, code, x, y, w, h = 1}) => ({
      index, code, x: x + w / 2, y: y + h / 2,
      extraX: Math.max(0, (w - 1) / 2), extraY: Math.max(0, (h - 1) / 2),
    }));
    this.byCode = new Map(this.keys.map(key => [key.code, key]));
    if (this.byCode.has('PrintScreen')) this.byCode.set('F13', this.byCode.get('PrintScreen'));
    const height = Math.max(1, ...keys.map(key => key.y + (key.h ?? 1)));
    this.verticalRadius = height * 0.61;
    this.waves = [];
  }

  fire(code, now) {
    if (!Number.isFinite(now)) throw new Error('触发时钟无效');
    const source = this.byCode.get(code);
    if (!source) return false;
    // A wide spacebar or tall Enter has one color over its whole cap. Measure
    // across the neighboring switch positions, including both ends of the cap.
    const distances = this.keys.map(key => {
      const dx = Math.max(0, Math.abs(key.x - source.x) - key.extraX - source.extraX);
      const dy = Math.max(0, Math.abs(key.y - source.y) - key.extraY - source.extraY);
      return Math.hypot(dx / 4, dy / this.verticalRadius);
    });
    this.waves.push({at: now, distances});
    if (this.waves.length > MAX_AURORA_BLOOMS) this.waves.shift();
    return true;
  }

  render(now, {speed = 4, brightness = 100} = {}) {
    if (!Number.isFinite(now)) throw new Error('触发时钟无效');
    if (!Number.isFinite(speed) || speed < 1 || speed > 10) throw new Error('触发速度应在 1–10 之间');
    const rate = speed / 4;
    this.waves = this.waves.filter(wave => (now - wave.at) * rate < AURORA_BLOOM_DURATION_MS);
    const colors = Array(this.canvasCount).fill(black);
    if (!this.waves.length || !brightness) return colors;
    const channels = new Uint8Array(this.canvasCount * 3);

    for (const {at, distances} of this.waves) {
      const age = (now - at) * rate;
      if (age < 0) continue;
      // As soon as the halo reaches its widest point, its outer edge moves
      // back toward the pressed key. The core fades last.
      const remaining = Math.min(1, (AURORA_BLOOM_DURATION_MS - age) / (AURORA_BLOOM_DURATION_MS - peakMs));
      const expansion = mix(0.10, 1, ease(0, peakMs, age)) * remaining ** 1.5;
      const envelope = ease(0, 85, age) * remaining;
      const mint = ease(150, peakMs, age) * (1 - ease(380, 1180, age));
      const core = teal.map((value, i) => mix(value, green[i], mint));

      for (const [i, key] of this.keys.entries()) {
        const radius = distances[i] / expansion;
        if (radius >= 1.13) continue;
        const intensity = (brightness / 100) * envelope * (1 - 0.43 * radius) * (1 - ease(0.76, 1.13, radius));
        const cyanWeight = ease(0.22, 0.57, radius);
        const violetWeight = ease(0.62, 0.93, radius);
        const offset = key.index * 3;
        for (let channel = 0; channel < 3; channel++) {
          const middle = mix(core[channel], cyan[channel], cyanWeight);
          const value = Math.round(mix(middle, violet[channel], violetWeight) * intensity);
          channels[offset + channel] = Math.max(channels[offset + channel], value);
        }
      }
    }

    for (const {index} of this.keys) {
      const offset = index * 3;
      colors[index] = '#' + Array.from(channels.subarray(offset, offset + 3),
        value => value.toString(16).padStart(2, '0')).join('');
    }
    return colors;
  }

  clear() { this.waves = []; }
  get activeWaves() { return this.waves.length; }
}

export function auroraBloomThumbnail(keys) {
  const bloom = new AuroraBloom(keys);
  const source = keys.find(key => key.code === 'KeyK') ?? keys[0];
  if (source) bloom.fire(source.code, 0);
  return bloom.render(peakMs);
}
