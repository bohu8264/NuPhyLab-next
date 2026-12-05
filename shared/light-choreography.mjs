import {canvasCountForLayout} from './keyboard-models.mjs';

const clamp = value => Math.max(0, Math.min(1, value));
const turn = 2 * Math.PI;
const black = '#000000';

function ease(from, to, value) {
  const t = clamp((value - from) / (to - from));
  return t * t * (3 - 2 * t);
}

// A soft edge with a finite radius leaves the unlit keys completely dark.
function spot(distance, radius) {
  return 1 - ease(0, radius, Math.abs(distance));
}

function lamp(shade, amount) {
  if (amount < 0.025) return black;
  return '#' + shade.map(channel =>
    Math.round(channel * clamp(amount)).toString(16).padStart(2, '0')).join('');
}

const sea = [53, 195, 248];
const foam = [164, 250, 231];
const ember = [250, 149, 70];
const starlight = [194, 221, 255];
const iris = [159, 113, 240];
const mint = [86, 223, 199];

// The crest travels along the uppermost keys, with a later, narrower echo
// on the row below. Both ends recede towards the middle before the loop.
function tidalArc(x, y, phase) {
  const rise = ease(0.04, 0.46, phase);
  const fall = ease(0.61, 0.97, phase);
  const radius = 0.55 * rise * (1 - fall);
  const light = ease(0, 0.15, phase) * (1 - ease(0.83, 1, phase));
  const fromCentre = Math.abs(x - 0.5);
  const crest = 1 - ease(radius - 0.035, radius + 0.045, fromCentre);
  const upper = spot(y, 0.30) * crest * light;
  const echo = spot(y - 0.24, 0.19) * spot(fromCentre - radius * 0.76, 0.105) * light;
  const keel = spot(x - 0.5, 0.105) * spot(y - (0.88 - 0.84 * rise), 0.30)
    * (1 - fall) * ease(0, 0.1, phase);
  return echo + keel > upper ? lamp(foam, Math.max(echo, keel)) : lamp(sea, upper);
}

// Three warm points hand the light from left to right. A cooler, slanted
// front then sweeps back across all rows, trailing a softer afterimage.
function starFerry(x, y, phase) {
  const outbound = ease(0.02, 0.58, phase);
  const starX = -0.08 + 1.14 * outbound;
  const starY = 0.49 + 0.23 * Math.sin(turn * (outbound * 1.4 + 0.08));
  const point = spot(x - starX, 0.105) * spot(y - starY, 0.32);
  const trace = spot(x - starX + 0.10, 0.14) * spot(y - starY + 0.10, 0.27);
  const glint = Math.max(point, trace * 0.32) * (1 - ease(0.55, 0.65, phase))
    * (0.68 + 0.32 * Math.cos(turn * 3 * outbound)) * ease(0, 0.09, phase);
  const sweepX = 1.28 - 1.64 * ease(0.51, 0.99, phase) + 0.14 * (y - 0.5);
  const front = spot(x - sweepX, 0.145);
  const wake = spot(x - sweepX - 0.11, 0.23) * 0.48;
  const sweep = Math.max(front, wake) * ease(0.51, 0.60, phase) * (1 - ease(0.92, 1, phase));
  return glint > sweep ? lamp(ember, glint) : lamp(starlight, sweep);
}

// A curved ribbon drifts between rows. A dark notch cuts through the
// ribbon and a small violet reflection follows on the adjacent row.
function inkPassage(x, y, phase) {
  const bend = 0.46 + 0.21 * Math.sin(turn * (x * 0.78 - phase));
  const beat = turn * (x - phase);
  const gap = ease(0.04, 0.23, Math.abs(Math.sin(beat * 0.5)));
  const ribbon = spot(y - bend, 0.25) * gap * (0.42 + 0.58 * (1 + Math.cos(beat - 1.3)) / 2);
  const reflection = spot(y - bend - 0.26, 0.21) * spot(Math.sin((beat + 0.7) * 0.5), 0.50);
  return ribbon > reflection * 0.65 ? lamp(mint, ribbon) : lamp(iris, reflection * 0.65);
}

const designs = [
  {id:'tidal-arc', name:'潮汐回廊', description:'一束青光升向顶排，向两端展开，短暂停留后收回中央。',
    sample:tidalArc, cover:15, duration:105},
  {id:'star-ferry', name:'星渡', description:'暖金星点向右接力，抵达后一道银蓝光锋向左掠过。',
    sample:starFerry, cover:29, duration:90},
  {id:'ink-passage', name:'墨间行', description:'青绿光带在键行间起伏，一道暗隙穿过，身后浮出紫色倒影。',
    sample:inkPassage, cover:13, duration:95},
];

export function choreographedPresets(keys) {
  const count = canvasCountForLayout(keys);
  const points = keys.map(key => ({index:key.index, x:key.x + key.w / 2, y:key.y + (key.h ?? 1) / 2}));
  const xs = points.map(point => point.x);
  const ys = points.map(point => point.y);
  const left = Math.min(...xs), top = Math.min(...ys);
  const width = Math.max(1, Math.max(...xs) - left), height = Math.max(1, Math.max(...ys) - top);
  for (const point of points) {
    point.x = (point.x - left) / width;
    point.y = (point.y - top) / height;
  }
  return designs.map(({id, name, description, sample, cover, duration}) => {
    const frames = Array.from({length:40}, (_, index) => {
      const colors = Array(count).fill(black);
      for (const point of points) colors[point.index] = sample(point.x, point.y, index / 40);
      return {colors, duration};
    });
    return {id, name, description, category:'motion', colors:[...frames[cover].colors],
      animation:{effect:'frames', direction:'right', speed:4, loop:true, frames}};
  });
}
