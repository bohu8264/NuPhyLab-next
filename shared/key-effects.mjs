import {effectPointColor} from './effect-palette.mjs';
import {canvasCountForLayout} from './keyboard-models.mjs';

// All distances are measured in key pitches, times in milliseconds at speed 4.
const white = [240, 250, 255], cyan = [30, 222, 255], blue = [36, 82, 244];
const lilac = [179, 127, 255], pink = [251, 61, 153], gold = [255, 186, 48];
const grass = [84, 148, 29], coral = [255, 145, 117];
const amber = [230, 71, 22], mint = [85, 255, 178], lime = [172, 251, 64];

function prismRelay({source, keys, flash}) {
  // Follow one actual switch per row. A stagger, split function row or a wide
  // space bar should not interrupt the path between the strike and the top rail.
  const rowOf = key => key.y - key.overY;
  const from = rowOf(source);
  const nearestByRow = new Map();
  for (const key of keys) {
    const row = rowOf(key);
    if (row >= from) continue;
    const previous = nearestByRow.get(row);
    if (!previous || Math.abs(key.x - source.x) < Math.abs(previous.x - source.x))
      nearestByRow.set(row, key);
  }
  let junction = source;
  for (const [row, key] of nearestByRow) {
    flash(key, 46 + (from - row) * 57, 192, white, cyan);
    if (row < rowOf(junction)) junction = key;
  }
  const splitAt = 76 + (from - rowOf(junction)) * 57;
  for (const key of keys) {
    if (rowOf(key) !== rowOf(junction)) continue;
    const distance = Math.abs(key.x - junction.x);
    flash(key, splitAt + distance * 36, 238, key.x < junction.x ? lilac : cyan, blue);
  }
}

function echoRings({neighbors, flash}) {
  for (const key of neighbors) {
    if (key.radius > 5.2) continue;
    flash(key, 68 + 74 * key.radius, 160, cyan, blue, 1 - 0.06 * key.radius);
    if (key.radius < 4.2) flash(key, 290 + 78 * key.radius, 155, lilac, blue, 0.78);
  }
}

function neonRails({neighbors, flash}) {
  for (const key of neighbors) {
    // Measured switch centers on the same physical row may be slightly offset.
    if (Math.abs(key.dy) > 0.36) continue;
    const distance = Math.abs(key.dx);
    const color = key.dx < 0 ? mint : pink;
    flash(key, 42 + distance * 41, 210, white, color);
    flash(key, 190 + distance * 41, 115, color, blue, 0.85);
  }
}

function emberFountain({trace, vertical}) {
  for (const spread of [-1, -0.48, 0, 0.48, 1]) {
    const height = 2.1 - Math.abs(spread) * 0.65;
    // An ember rises quickly and cools on its way back down.
    trace(t => [t * spread * 5.1, vertical * 4 * height * t * (1 - t)],
      52, 740 + 70 * Math.abs(spread), 0.88, 265, gold, amber);
  }
}

function prismFan({neighbors, horizontal, vertical, flash}) {
  const beams = [[-0.54, pink], [0, cyan], [0.54, gold]];
  for (const key of neighbors) {
    const along = key.dx * horizontal;
    if (along <= 0 || along > 8.2) continue;
    for (const [slope, color] of beams) {
      const offset = Math.abs(key.dy - slope * along * vertical);
      if (offset < 0.72) flash(key, 45 + 56 * along, 230, color, color, 1 - offset * 0.9);
    }
  }
}

function iceFracture({trace, horizontal, vertical}) {
  const splinters = [
    [[0, 0], [1.45, 0], [2.35, 0.95], [3.4, 0.92], [4.4, -0.12], [6, 0.03]],
    [[1.45, 0], [2.25, -1.1], [3.3, -1.4]],
    [[2.35, 0.95], [2.7, 1.85], [4.05, 2]],
    [[4.4, -0.12], [5.1, -1.1], [6.3, -1.2]],
    [[0, 0], [-1.25, 0.82], [-2.6, 0.9]],
  ];
  const starts = [48, 134, 200, 292, 92];
  splinters.forEach((points, branch) => {
    const segments = points.length - 1;
    trace(t => {
      const pos = t * segments, i = Math.min(Math.floor(pos), segments - 1), part = pos - i;
      const [x, y] = points[i], [nextX, nextY] = points[i + 1];
      return [(x + (nextX - x) * part) * horizontal, (y + (nextY - y) * part) * vertical];
    }, starts[branch], 60 * segments, 0.72, 480 - branch * 40, white, cyan);
  });
}

function satelliteTrail({source, trace, horizontal, vertical, flash}) {
  const orbit = turn => {
    const angle = turn * Math.PI * 2, offset = 1 - Math.cos(angle), lateral = Math.sin(angle);
    return [horizontal * (2.1 * offset + 0.8 * lateral), vertical * (0.85 * offset - 1.2 * lateral)];
  };
  // Split the orbit so that the satellite can cross the same key on its return.
  for (let half = 0; half < 2; half++)
    trace(t => orbit((half + t) / 2), 55 + half * 480, 480, 0.91, 360, white, lilac);
  flash(source, 995, 170, white, lilac);
}

function fireflies({neighbors, source, flash}) {
  // Rank a sparse local constellation deterministically, so the same key and
  // artwork produce the same motion in the library, editor and USB player.
  const around = neighbors.filter(key => key.radius <= 4.3).map(key => {
    let bits = Math.imul(key.index + 1, 0x45d9f3b) ^ Math.imul(source.index + 1, 0x27d4eb2d);
    bits = Math.imul(bits ^ (bits >>> 16), 0x85ebca6b);
    return {key, rank:bits >>> 0, variation:(bits & 0xffff) / 0x10000};
  }).sort((a, b) => a.rank - b.rank).slice(0, 8);
  for (const {key, variation} of around) {
    const when = 58 + 101 * key.radius + 110 * variation;
    const color = variation < 0.64 ? lime : gold;
    flash(key, when, 245, color, grass);
    if (variation < 0.18) flash(key, when + 315, 185, lime, grass, 0.62);
  }
}

function silkRibbon({neighbors, horizontal, vertical, flash}) {
  for (const key of neighbors) {
    const along = key.dx * horizontal;
    if (along <= 0 || along > 10.5) continue;
    const bend = vertical * 1.65 * Math.sin(0.94 * along);
    const offset = Math.abs(key.dy - bend);
    if (offset >= 1.18) continue;
    const head = along % 5 < 2.5 ? coral : pink;
    flash(key, 45 + 68 * along, 390, head, lilac, 1 - 0.68 * offset);
  }
}

const designs = [
  {id:'echo-rings', name:'涟漪双环', englishName:'Echo Rings',
    description:'青蓝水环从按键荡开，第二圈紫色涟漪紧随其后。', englishDescription:'A cyan ripple spreads from the key, followed by a smaller violet ring.',
    score:echoRings, paletteColors:[cyan,lilac,blue], strike:cyan, thumbnailMs:380},
  {id:'rail-runner', name:'霓虹双轨', englishName:'Neon Rails',
    description:'薄荷绿和玫红从按下的键向左右飞驰，在同一行留下两截光尾。', englishDescription:'Mint and pink race in opposite directions along the pressed row, each with a trailing pulse.',
    score:neonRails, paletteColors:[white,mint,pink,blue], strike:white, thumbnailMs:275},
  {id:'ember-fountain', name:'火花喷泉', englishName:'Ember Fountain',
    description:'金色火星从指尖迸开，沿弧线落下，冷却成橘红。', englishDescription:'Golden embers leap from the key and cool to orange as they fall.',
    score:emberFountain, paletteColors:[gold,amber], strike:gold, thumbnailMs:455},
  {id:'prism-fan', name:'三棱镜', englishName:'Prism Fan',
    description:'按键亮起一道白光，向键盘内侧分出玫红、冰蓝和金黄三束光。', englishDescription:'A white strike splits into pink, ice-blue and golden rays across the board.',
    score:prismFan, paletteColors:[white,pink,cyan,gold], strike:white, thumbnailMs:363},
  {id:'ice-fracture', name:'冰川裂纹', englishName:'Ice Fracture',
    description:'冰白细线从落键处折转分叉，裂纹留下渐暗的蓝色余光。', englishDescription:'Fine white cracks fork from the pressed key and leave a fading blue afterglow.',
    score:iceFracture, paletteColors:[white,cyan], strike:white, thumbnailMs:386},
  {id:'orbit-trail', name:'卫星轨迹', englishName:'Satellite Trail',
    description:'白色光点拖着淡紫色尾巴绕行一圈，回到最初按下的键。', englishDescription:'A white satellite traces a lavender orbit and returns to the key that launched it.',
    score:satelliteTrail, paletteColors:[lilac,white], strike:lilac, thumbnailMs:585},
  {id:'fireflies', name:'指尖萤火', englishName:'Fingertip Fireflies',
    description:'邻近键上陆续亮起黄绿色萤火，错落闪烁后隐去。', englishDescription:'A scattering of yellow-green fireflies blinks across nearby keys.',
    score:fireflies, paletteColors:[lime,gold,grass], strike:lime, thumbnailMs:470},
  {id:'silk-ribbon', name:'绸带穿梭', englishName:'Silk Ribbon',
    description:'一条珊瑚粉绸带从落键处出发，在各排键之间弯曲穿行。', englishDescription:'A coral ribbon weaves across the rows from the pressed key.',
    score:silkRibbon, paletteColors:[pink,coral,lilac], strike:pink, thumbnailMs:480},
  {id:'prism-relay', name:'折光回信', englishName:'Prism Relay',
    description:'光从落键处逐排向上，在顶排分成青紫两束，向两侧渐次熄灭。', englishDescription:'Light rises from the pressed key and splits into two fading beams along the top row.',
    score:prismRelay, strike:white, paletteColors:[white, cyan, lilac, blue], thumbnailMs:378},
];

export const KEY_EFFECT_PRESETS = Object.freeze(designs.map(({id, name, englishName, description, englishDescription, paletteColors}) =>
  Object.freeze({id, name, englishName, description, englishDescription,
    palette:Object.freeze(paletteColors.map(rgb=>'#'+rgb.map(channel=>channel.toString(16).padStart(2,'0')).join('')))})));
const byId = new Map(designs.map(design => [design.id, design]));
export const isDesignedKeyEffect = id => byId.has(id);
const maxWaves = 32;
const black = '#000000';

function switchDistance(delta, combinedOverhang) {
  return Math.sign(delta) * Math.max(0, Math.abs(delta) - combinedOverhang);
}

class KeyEffect {
  constructor(keys, design) {
    this.count = canvasCountForLayout(keys);
    this.design = design;
    this.keys = keys.map(({code, index, x, y, w, h = 1}) => ({
      code, index, x:x + w / 2, y:y + h / 2, overX:Math.max(0, (w - 1) / 2), overY:Math.max(0, (h - 1) / 2),
    }));
    this.sources = new Map(this.keys.map(key => [key.code, key]));
    this.midX = (Math.max(...this.keys.map(key => key.x)) + Math.min(...this.keys.map(key => key.x))) / 2;
    this.midY = (Math.max(...this.keys.map(key => key.y)) + Math.min(...this.keys.map(key => key.y))) / 2;
    this.scores = new Map();
    this.waves = [];
  }

  score(source) {
    const neighbors = this.keys.filter(key => key.index !== source.index).map(key => {
      const dx = switchDistance(key.x - source.x, key.overX + source.overX);
      const dy = switchDistance(key.y - source.y, key.overY + source.overY);
      return {index:key.index, dx, dy, radius:Math.hypot(dx, dy)};
    });
    const flashes = [];
    let duration = 0;
    const flash = (key, at, length, head, tail, strength = 1) => {
      flashes.push({index:key.index, at, length, head, tail, strength});
      duration = Math.max(duration, at + length);
    };
    const horizontal = source.x <= this.midX ? 1 : -1;
    const vertical = source.y < this.midY ? 1 : -1;
    const trace = (curve, start, travel, width, afterglow, head, tail) => {
      // Sample the path once per source, then play each LED when the particle
      // passes nearest its switch. Intermediate curve samples are never frames.
      const steps = 32;
      const samples = Array.from({length:steps + 1}, (_, i) => curve(i / steps));
      for (const key of neighbors) {
        let best = width * width, nearest = -1;
        for (let i = 0; i < samples.length; i++) {
          const dx = samples[i][0] - key.dx, dy = samples[i][1] - key.dy;
          const distance2 = dx * dx + dy * dy;
          if (distance2 < best) { best = distance2; nearest = i; }
        }
        if (nearest >= 0) flash(key, start + travel * nearest / steps, afterglow, head, tail, 1 - 0.82 * best / (width * width));
      }
    };
    flash(source, 0, 230, this.design.strike, this.design.strike);
    this.design.score({source, keys:this.keys, neighbors, horizontal, vertical, flash, trace});
    // Persist role coordinates with the cached score so animation callbacks
    // do not have to inspect the whole design or rescore after a color edit.
    const roleColors = this.design.paletteColors ?? flashes.flatMap(f => [f.head, f.tail]);
    const roles = [...new Set(roleColors.map(rgb => rgb.join(',')))];
    const positions = new Map(roles.map((color, i) => [color, i / Math.max(1, roles.length - 1)]));
    for (const flash of flashes) {
      flash.headPosition = positions.get(flash.head.join(','));
      flash.tailPosition = positions.get(flash.tail.join(','));
    }
    return {flashes, duration};
  }

  fire(code, now) {
    if (!Number.isFinite(now)) throw new Error('触发时钟无效');
    const source = this.sources.get(code);
    if (!source) return false;
    if (!this.scores.has(code)) this.scores.set(code, this.score(source));
    this.waves.push({start:now, score:this.scores.get(code)});
    if (this.waves.length > maxWaves) this.waves.shift();
    return true;
  }

  render(now, config = {}) {
    const {speed = 4, brightness = 100} = config;
    if (!Number.isFinite(now)) throw new Error('触发时钟无效');
    if (!Number.isFinite(speed) || speed < 1 || speed > 10) throw new Error('触发速度应在 1–10 之间');
    if (!Number.isFinite(brightness) || brightness < 0 || brightness > 100) throw new Error('作品亮度应在 0–100 之间');
    const rate = speed / 4;
    this.waves = this.waves.filter(w => (now - w.start) * rate < w.score.duration);
    const out = Array(this.count).fill(black);
    if (!this.waves.length || !brightness) return out;
    const pixels = new Uint8Array(this.count * 3);
    const selectColor = effectPointColor(config);
    for (const wave of this.waves) {
      const age = (now - wave.start) * rate;
      for (const {index, at, length, head, tail, strength, headPosition, tailPosition} of wave.score.flashes) {
        const t = (age - at) / length;
        if (t < 0 || t >= 1) continue;
        const rise = at === 0 ? 1 : Math.min(1, t * 8);
        const value = rise * (1 - t) * (1 + 0.6 * t) * strength * (brightness / 100);
        const tint = Math.min(1, t * 1.9);
        const offset = index * 3;
        const selected = selectColor && selectColor(
          head.map((channel, c) => channel + (tail[c] - channel) * tint),
          headPosition + (tailPosition - headPosition) * tint);
        for (let c = 0; c < 3; c++) {
          const level = Math.round((selected ? selected[c] : head[c] + (tail[c] - head[c]) * tint) * value);
          if (level > pixels[offset + c]) pixels[offset + c] = level;
        }
      }
    }
    for (const {index} of this.keys) {
      const i = index * 3, rgb = (pixels[i] << 16) | (pixels[i + 1] << 8) | pixels[i + 2];
      if (rgb) out[index] = '#' + (0x1000000 + rgb).toString(16).slice(1);
    }
    return out;
  }

  clear() { this.waves = []; }
  get activeWaves() { return this.waves.length; }
}

export function createDesignedKeyEffect(keys, id) {
  const design = byId.get(id);
  return design ? new KeyEffect(keys, design) : null;
}

export function designedKeyThumbnail(keys, config) {
  const design = byId.get(config.effect);
  const effect = new KeyEffect(keys, design);
  const code = keys.find(key => key.code === 'KeyG')?.code ?? keys[0]?.code;
  if (code) effect.fire(code, 0);
  return effect.render(design.thumbnailMs, {...config, speed:4});
}
