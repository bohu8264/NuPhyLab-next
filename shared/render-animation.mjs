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
    const output = Array(colors.length).fill("#000000"),
      vertical = ["up", "down"].includes(animation.direction),
      extent = vertical ? 6 : 17;
    const step = Math.floor(t * speed),
      delta = (["left", "up"].includes(animation.direction) ? -1 : 1) * step;
    for (const source of keyboardLayout) {
      if (colors[source.index] === "#000000") continue;
      let pos = (vertical ? source.y : source.x + source.w / 2) + delta;
      if (animation.loop) pos = ((pos % extent) + extent) % extent;
      if (pos < 0 || pos >= extent) continue;
      const candidates = keyboardLayout.filter((k) =>
        vertical
          ? Math.abs(k.x + k.w / 2 - (source.x + source.w / 2)) < 0.7
          : k.y === source.y,
      );
      let best = null,
        distance = Infinity;
      for (const k of candidates) {
        const d = Math.abs((vertical ? k.y : k.x + k.w / 2) - pos);
        if (d < distance) {
          best = k;
          distance = d;
        }
      }
      if (best && distance < 0.7) output[best.index] = colors[source.index];
    }
    return output;
  }
  return [...colors];
}
export function animationDuration(a) {
  if (a.loop || a.effect === "static") return Infinity;
  if (a.effect === "frames")
    return (
      (a.frames ?? []).reduce((n, f) => n + f.duration, 0) /
      ((a.speed ?? 4) / 4)
    );
  if (a.effect === "move")
    return (
      ((["up", "down"].includes(a.direction) ? 6 : 17) / (a.speed || 4)) * 1000
    );
  return ((2 * Math.PI) / ((a.speed || 4) * 0.9)) * 1000;
}
