import { replayAirPaint } from './air-paint.mjs';
import { layout, hsv } from "./layout.mjs";
import { hexToHsv, hsvToHex, scaleColor } from "./color.mjs";
import { DEFAULT_EFFECT_PALETTE, recolorEffectFrame, sampleEffectPalette } from "./effect-palette.mjs";

import {artworkSourceColors} from "./effect-source-colors.mjs";

export {scaleColor} from "./color.mjs";

/** Rotate rendered artwork colors without changing its stored palette or timing. */
export function applyHueShift(colors, degrees = 0) {
  if (!Number.isFinite(degrees) || degrees < -180 || degrees > 180)
    throw new RangeError("色相偏移应在 -180–180 度之间");
  // Legacy output must retain its original bytes, including HEX letter case.
  if (degrees === 0) return [...colors];
  return colors.map(color => {
    const hsv = hexToHsv(color);
    // Achromatic colors have no hue to rotate; preserve their bytes as well.
    return hsv.s === 0 ? color : hsvToHex({ ...hsv, h: hsv.h + degrees });
  });
}

function artworkColor(animation) {
  const value = animation.colorOverride;
  if (value === undefined) return undefined;
  if (typeof value !== "string" || !/^#[a-f0-9]{6}$/i.test(value))
    throw new RangeError("整体颜色必须是有效的 RGB 颜色");
  return value.toLowerCase();
}

function colorArtwork(colors, color) {
  return colors.map(value => value.toLowerCase() === "#000000" ? value : color);
}

/** Apply saved artwork appearance to a still image, leaving source frames intact. */
export function applyArtworkAppearance(colors, animation = {}, keyboardLayout = layout, sourceColors = colors) {
  const brightness = animation.brightness === undefined ? 100 : animation.brightness;
  if (!Number.isFinite(brightness) || brightness < 0 || brightness > 100)
    throw new RangeError("作品亮度应在 0–100 之间");
  let shifted;
  if (animation.colorMode) {
    const families = animation.colorMode === "colorful"
      ? artworkSourceColors(sourceColors, animation.effect === "frames" ? animation.frames : undefined)
      : undefined;
    shifted = recolorEffectFrame(colors, animation, keyboardLayout, families);
  } else {
    const color = artworkColor(animation);
    shifted = color === undefined ? applyHueShift(colors, animation.hueShift) : colorArtwork(colors, color);
  }
  // Avoid a HEX round-trip for legacy/100% output, preserving letter case too.
  return brightness === 100 ? shifted : shifted.map(color => scaleColor(color, brightness / 100));
}

export function renderAnimation(colors, animation, elapsed, keyboardLayout = layout) {
  if (animation.colorMode) {
    if (animation.effect === "wave") {
      const output = Array(colors.length).fill("#000000");
      const t = elapsed / 1000 * (animation.speed ?? 4);
      for (const key of keyboardLayout) {
        const cycle = key.x / 18 - t * 0.035 + key.y * 0.055;
        const phase = cycle - Math.floor(cycle);
        const amount = (1 - Math.cos(phase * 2 * Math.PI)) / 2;
        output[key.index] = animation.colorMode === "single"
          ? scaleColor(animation.color ?? "#ffffff", 0.12 + 0.88 * amount)
          : sampleEffectPalette(animation.palette ?? DEFAULT_EFFECT_PALETTE, amount);
      }
      return applyArtworkAppearance(output, {brightness: animation.brightness}, keyboardLayout);
    }
    const rendered = renderUnshiftedAnimation(colors, animation, elapsed, keyboardLayout);
    return applyArtworkAppearance(rendered, animation, keyboardLayout, colors);
  }
  const color = artworkColor(animation);
  if (color === undefined) {
    const output = renderUnshiftedAnimation(colors, animation, elapsed, keyboardLayout);
    return applyArtworkAppearance(output, animation);
  }
  // Colour the source before the effect. Replacing rendered RGB afterwards
  // would erase a breathing envelope and turn the animation into a still.
  const source = colorArtwork(colors, color);
  const output = renderUnshiftedAnimation(source, animation, elapsed, keyboardLayout, color);
  return applyArtworkAppearance(output, {...animation, colorOverride: undefined, hueShift: 0});
}

function blendColors(left, right, amount) {
  if (left === right) return left;
  const a = parseInt(left.slice(1),16), b = parseInt(right.slice(1),16);
  let rgb = 0;
  for (const shift of [16,8,0]) {
    const from = (a >> shift) & 255, to = (b >> shift) & 255;
    rgb |= Math.round(from + (to - from) * amount) << shift;
  }
  return '#' + rgb.toString(16).padStart(6,'0');
}

// The original 17-by-6 animation cycle includes a gap on the compact boards.
// Keep that timing, but never fold a full-size board's numpad onto its left edge.
const movementLayouts = new WeakMap();
function movementLayout(keys) {
  let value = movementLayouts.get(keys);
  if (!value) {
    let width = 17, height = 6;
    for (const key of keys) {
      width = Math.max(width, Math.ceil(key.x + key.w));
      height = Math.max(height, Math.floor(key.y) + 1);
    }
    value = {width, height, steps:new Map()};
    movementLayouts.set(keys, value);
  }
  return value;
}

// Only the integer displacement changes where each switch lands. Cache indices,
// never colours, so editing or previewing a second artwork reuses the geometry.
function moveColors(colors, keys, direction, step, loop) {
  const output = Array(colors.length).fill("#000000");
  const {width, height, steps} = movementLayout(keys);
  const vertical = direction === "up" || direction === "down";
  const extent = vertical ? height : width;
  if (!Number.isFinite(step) || (!loop && Math.abs(step) >= extent)) return output;
  const delta = (direction === "left" || direction === "up" ? -1 : 1) * (step % extent);
  const id = (vertical ? "y" : "x") + (loop ? "wrap" : "once") + delta;
  let targets = steps.get(id);
  if (!targets) {
    targets = keys.map(source => {
      const x = source.x + source.w / 2;
      let pos = (vertical ? source.y : x) + delta;
      if (loop) pos = ((pos % extent) + extent) % extent;
      if (pos < 0 || pos >= extent) return -1;
      let best = -1, distance = 0.7;
      for (const key of keys) {
        const cx = key.x + key.w / 2;
        if (vertical ? Math.abs(cx - x) >= 0.7 : key.y !== source.y) continue;
        const d = Math.abs((vertical ? key.y : cx) - pos);
        if (d < distance) {
          best = key.index;
          distance = d;
        }
      }
      return best;
    });
    steps.set(id, targets);
  }
  for (let i = 0; i < keys.length; i++) {
    const source = colors[keys[i].index];
    if (targets[i] >= 0 && source !== "#000000") output[targets[i]] = source;
  }
  return output;
}

function renderUnshiftedAnimation(colors, animation, elapsed, keyboardLayout = layout, color) {
  const speed = animation.speed ?? 4,
    t = elapsed / 1000,
    effect = animation.effect ?? "static";
  if (effect === "static") return [...colors];
  if (effect === "frames") {
    const frames = animation.frames ?? [];
    if (!frames.length) return [...colors];
    const duration = frames.reduce((n, f) => n + f.duration, 0);
    // Stored frame durations describe speed 4. Keep the saved frames intact and
    // apply the same playback rate here and in animationDuration.
    const position = Math.max(0, elapsed) * (speed / 4);
    let at = animation.loop
      ? position % duration
      : Math.min(position, duration);
    for (let i = 0; i < frames.length; i++) {
      const f = frames[i];
      if (at < f.duration) {
        if (f.airPaintRange && animation.airPaint) {
          const [start, span] = f.airPaintRange;
          return replayAirPaint(keyboardLayout, colors.length, animation.airPaint, start + at / f.duration * span, color);
        }
        if (animation.frameBlend && i + 1 < frames.length && at > 0) {
          // Very long holds (especially a pen lift) must stay dark until near the next drawing.
          const span = f.duration > 320 && f.colors.every(c => c === "#000000") ? 80 : f.duration;
          const mix = Math.max(0, 1 - (f.duration - at) / span);
          if (mix > 0) {
            const next = frames[i + 1].colors;
            const source = color === undefined ? f.colors : colorArtwork(f.colors,color);
            const target = color === undefined ? next : colorArtwork(next,color);
            return source.map((value, key) => blendColors(value, target[key], mix));
          }
        }
        return color === undefined ? [...f.colors] : colorArtwork(f.colors,color);
      }
      at -= f.duration;
    }
    return color === undefined ? [...frames.at(-1).colors] : colorArtwork(frames.at(-1).colors, color);
  }
  if (effect === "pulse") {
    const power = 0.12 + 0.88 * (0.5 - 0.5 * Math.cos(t * speed * 0.9));
    return colors.map((c) => scaleColor(c, power));
  }
  if (effect === "wave") {
    const output = Array(colors.length).fill("#000000");
    for (const k of keyboardLayout) {
      const phase = (((k.x / 18 - t * speed * 0.035 + k.y * 0.055) % 1) + 1) % 1;
      if (color === undefined) output[k.index] = hsv(phase);
      else if (colors[k.index]?.toLowerCase() !== "#000000")
        output[k.index] = scaleColor(color, 0.12 + 0.88 * (0.5 - 0.5 * Math.cos(phase * 2 * Math.PI)));
    }
    return output;
  }
  if (effect === "move") {
    return moveColors(colors, keyboardLayout, animation.direction, Math.floor(t * speed), animation.loop);
  }
  return [...colors];
}
export function animationDuration(a, keyboardLayout = layout) {
  if (a.loop || a.effect === "static") return Infinity;
  if (a.effect === "frames")
    return (
      (a.frames ?? []).reduce((n, f) => n + f.duration, 0) /
      ((a.speed ?? 4) / 4)
    );
  if (a.effect === "move") {
    const {width, height} = movementLayout(keyboardLayout);
    return (["up", "down"].includes(a.direction) ? height : width) * 1000 / (a.speed || 4);
  }
  return ((2 * Math.PI) / ((a.speed || 4) * 0.9)) * 1000;
}
