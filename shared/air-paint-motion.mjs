// Each pair stores elapsed milliseconds and a packed position with its pen-lift and ripple flags.
const axis = 0x1000000;
const maxPoints = 98304;
const maxPacked = axis * axis * 4 - 1;
const quantize = n => Math.round(Math.min(1, Math.max(0, n)) * (axis - 1));

export class AirPaintMotionRecorder {
  points = [];
  stride = 1;
  count = 0;
  lastTime = -Infinity;
  pendingLift = false;
  finalPoint = null;

  add(point) {
    const t = Math.round(point.t);
    if (t <= this.lastTime) return;
    this.pendingLift ||= !!point.lift || t - this.lastTime > 160;
    this.lastTime = t;
    const position = (quantize(point.x) * axis + quantize(point.y)) * 4;
    const packed = position + (this.pendingLift ? 1 : 0) + (point.ring ? 2 : 0);
    this.finalPoint = [t, packed];
    if (this.count++ % this.stride) return;
    if (this.points.length >= maxPoints * 2) {
      // Keep the entire time range under a fixed memory budget during multi-hour sessions.
      // Carry a skipped lift forward so replay never draws across an occlusion.
      const compact = [];
      for (let i = 0; i < this.points.length; i += 4) {
        const p = this.points[i + 1];
        const lifted = (p % 2) || (i > 0 && this.points[i - 1] % 2);
        compact.push(this.points[i], p - p % 2 + Number(!!lifted));
      }
      this.pendingLift ||= !!(this.points.at(-1) % 2);
      this.points = compact;
      this.stride *= 2;
    }
    const value = packed - packed % 2 + Number(this.pendingLift);
    this.points.push(t, value);
    this.finalPoint = [t, value];
    this.pendingLift = false;
  }

  snapshot(brush, color) {
    const points = this.points.slice();
    if (this.finalPoint && points.at(-2) !== this.finalPoint[0]) points.push(...this.finalPoint);
    return {brush, color, points, ...(this.stride > 1 ? {resampled:true} : {})};
  }
}

export function validAirPaintMotion(motion) {
  if (!motion || !['comet', 'ripple'].includes(motion.brush) || typeof motion.color !== 'string' || !/^#[0-9a-f]{6}$/i.test(motion.color) ||
      (motion.resampled !== undefined && motion.resampled !== true)) return false;
  const p = motion.points;
  if (!Array.isArray(p) || !p.length || p.length % 2 || p.length > (maxPoints + 1) * 2) return false;
  for (let i = 0; i < p.length; i += 2) {
    if (!Number.isSafeInteger(p[i]) || p[i] < 0 || (i && p[i] <= p[i-2]) ||
        !Number.isSafeInteger(p[i+1]) || p[i+1] < 0 || p[i+1] > maxPacked) return false;
  }
  return true;
}

export function validAirPaintRange(range) {
  return Array.isArray(range) && range.length === 2 && Number.isSafeInteger(range[0]) && range[0] >= 0 &&
    Number.isSafeInteger(range[1]) && range[1] > 0 && Number.isSafeInteger(range[0] + range[1]);
}

function unpack(points, index) {
  const value = points[2 * index + 1];
  const pos = Math.floor(value / 4);
  return {t:points[2 * index], x:Math.floor(pos / axis) / (axis - 1), y:(pos % axis) / (axis - 1),
    lift:value % 2 === 1, ring:value % 4 >= 2};
}

// Seek to just the brush's visible history. Per-frame work is independent of recording duration.
export function motionWindow(motion, time, fadeMs) {
  const points = motion.points, count = points.length / 2, from = time - fadeMs;
  let lo = 0, hi = count;
  while (lo < hi) {
    const mid = Math.floor((lo + hi) / 2);
    if (points[mid * 2] < from) lo = mid + 1;
    else hi = mid;
  }
  const result = [];
  let previous;
  for (let i = Math.max(0, lo - 1); i < count; i++) {
    const p = unpack(points,i);
    if (motion.resampled && previous && !p.lift && p.t - previous.t > 65) {
      // Interpolate only continuous portions thinned by the long-session memory bound.
      const dt = p.t - previous.t;
      const steps = Math.ceil(dt / 40), step = dt / steps;
      const start = Math.max(1, Math.floor((from - previous.t) / step) - 1);
      for (let j = start; j < steps; j++) {
        const t = previous.t + step * j;
        if (t > time) break;
        result.push({t, x:previous.x + (p.x - previous.x)*j/steps, y:previous.y + (p.y - previous.y)*j/steps,
          lift:false, ring:Math.floor(t/180) !== Math.floor((t-step)/180)});
      }
    }
    if (p.t > time) break;
    result.push(p);
    previous = p;
  }
  return result;
}
