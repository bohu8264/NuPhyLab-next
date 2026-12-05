import { AirPaintMotionRecorder, motionWindow } from './air-paint-motion.mjs';
import { blank, getLayoutForModel } from './layout.mjs';

export const AIR_PAINT_FRAME_MS = 80;
const fadeMs = 720;
const clamp = (value, low, high) => Math.max(low, Math.min(high, value));

export function airPaintCanvas(modelId) {
  const keys = getLayoutForModel(modelId);
  return {
    width: Math.max(...keys.map(k => k.x + k.w)),
    height: Math.max(...keys.map(k => k.y + k.h)),
    keys, off: blank(modelId)
  };
}

export function airPaintFrame(canvas, samples, time, color, brush) {
  const result = canvas.off.slice();
  if (!samples.length || !/^#[\da-f]{6}$/i.test(color)) return result;
  const rgb = [1, 3, 5].map(i => parseInt(color.slice(i, i + 2), 16));
  const levels = new Float32Array(result.length);
  const ripple = brush === 'ripple';
  let lastRing = -Infinity;
  for (let i = 0; i < samples.length; i++) {
    const point = samples[i];
    if (point.t > time) break;
    const previous = samples[i - 1];
    // Anchor ring spacing to the stroke, so rings never slide backwards when old samples expire.
    if (ripple && !(point.ring ?? (point.lift || point.t - lastRing >= 180))) continue;
    if (ripple) lastRing = point.t;
    const age = time - point.t;
    if (age >= fadeMs) continue;
    const fade = (1 - age / fadeMs) ** 1.5;
    const x = .5 + point.x * (canvas.width - 1);
    const y = .5 + point.y * (canvas.height - 1);
    const continuous = !ripple && previous && !point.lift && point.t - previous.t <= 160;
    const dx = continuous ? (previous.x - point.x) * (canvas.width - 1) : 0;
    const dy = continuous ? (previous.y - point.y) * (canvas.height - 1) : 0;
    const distanceSquared = dx * dx + dy * dy;
    for (const key of canvas.keys) {
      const cx = key.x + key.w / 2, cy = key.y + key.h / 2;
      const along = distanceSquared ? clamp(((cx - x) * dx + (cy - y) * dy) / distanceSquared, 0, 1) : 0;
      const kx = Math.max(0, Math.abs(cx - x - dx * along) - Math.max(0, (key.w - 1) / 2));
      const ky = Math.max(0, Math.abs(cy - y - dy * along) - Math.max(0, (key.h - 1) / 2));
      const d = Math.hypot(kx, ky);
      const radial = ripple ? Math.abs(d - age * 0.006) : d;
      const light = clamp(1 - radial / (ripple ? 1.10 : 1.32), 0, 1) * fade;
      levels[key.index] = Math.max(levels[key.index], light);
    }
  }
  for (const key of canvas.keys) {
    const level = levels[key.index];
    if (level > 0) result[key.index] = '#' + rgb.map(v => Math.round(v * level).toString(16).padStart(2, '0')).join('');
  }
  return result;
}

// A live brush only needs its fading trail. Save the timed pen path separately
// from the limited number of editable keyframes shown by the animation editor.
export class AirPaintTrace {
  recent = [];
  motion = new AirPaintMotionRecorder();
  duration = 0;
  first = null;
  lastRing = -Infinity;

  add(sample) {
    const point = {...sample, ring: sample.lift || sample.t - this.lastRing >= 180};
    if (point.ring) this.lastRing = point.t;
    this.first ??= point;
    this.duration = point.t;
    this.motion.add(point);
    this.recent.push(point);
    while (this.recent.length > 1 && this.recent[1].t < point.t - fadeMs) this.recent.shift();
  }
}

const playbackCanvases = new WeakMap();
export function replayAirPaint(keys, count, motion, time, tint = motion.color) {
  let canvas = playbackCanvases.get(keys);
  if (!canvas || canvas.off.length !== count) {
    canvas = {keys, width:Math.max(...keys.map(k => k.x + k.w)),
      height:Math.max(...keys.map(k => k.y + (k.h ?? 1))), off:Array(count).fill('#000000')};
    playbackCanvases.set(keys,canvas);
  }
  return airPaintFrame(canvas, motionWindow(motion, time, fadeMs), time, tint, motion.brush);
}

export function airPaintAnimation(canvas, input, duration, color, brush) {
  const trace = input instanceof AirPaintTrace ? input : new AirPaintTrace();
  if (Array.isArray(input)) for (const sample of input) trace.add(sample);
  if (!trace.first) return null;
  const last = Math.max(trace.duration, Number.isFinite(duration) ? duration : 0);
  const motion = trace.motion.snapshot(brush, color);
  let step = AIR_PAINT_FRAME_MS;
  while (trace.duration / step >= 108) step *= 2;
  const end = Math.ceil((last + fadeMs) / AIR_PAINT_FRAME_MS) * AIR_PAINT_FRAME_MS;
  const times = [];
  // A long pause after the final stroke belongs to the dark frame. Stretching the
  // lit frames to cover that pause leaves the first few LEDs glowing for seconds.
  for (let t = 0; t <= trace.duration; t += step) times.push(t);
  let tail = Math.ceil(trace.duration / AIR_PAINT_FRAME_MS) * AIR_PAINT_FRAME_MS;
  if (tail <= times.at(-1)) tail = times.at(-1) + AIR_PAINT_FRAME_MS;
  const faded = Math.ceil((trace.duration + fadeMs) / AIR_PAINT_FRAME_MS) * AIR_PAINT_FRAME_MS;
  for (let t = tail; t <= faded; t += AIR_PAINT_FRAME_MS) times.push(t);
  if (end > faded) times.push(end);
  const frames = times.map((t,i) => {
    const duration = (times[i+1] ?? t + AIR_PAINT_FRAME_MS) - t;
    return {colors:replayAirPaint(canvas.keys, canvas.off.length, motion, t), duration, airPaintRange:[t,duration]};
  });
  return {colors:frames[0].colors.slice(), animation:{effect:'frames', direction:'right', speed:4, loop:true,
    timing:'recorded', airPaint:motion, frames}};
}
