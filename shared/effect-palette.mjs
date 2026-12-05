import {hexToHsv, scaleColor} from './color.mjs';

export const DEFAULT_EFFECT_PALETTE = Object.freeze(['#3adaff', '#a477ff', '#ff669d']);
const isRGB = color => typeof color === 'string' && /^#[0-9a-f]{6}$/i.test(color);

export function validateEffectPalette(value) {
  if (!Array.isArray(value) || value.length < 2 || value.length > 8 ||
      !Array.from(value).every(isRGB)) throw new RangeError('彩色调色板需要 2–8 个有效的 RGB 颜色');
  return value.map(color => color.toLowerCase());
}

/** Interpolate the ordered stops. Keep their chosen luminance, including black. */
export function sampleEffectPalette(palette, position) {
  const point = Math.min(1, Math.max(0, position)) * (palette.length - 1);
  const index = Math.floor(point), amount = point - index;
  if (!amount) return palette[index];
  const left = parseInt(palette[index].slice(1), 16), right = parseInt(palette[index+1].slice(1), 16);
  const channel = shift => {
    const a = (left >>> shift) & 255, b = (right >>> shift) & 255;
    return Math.round(a + (b - a) * amount);
  };
  const rgb = channel(16) << 16 | channel(8) << 8 | channel(0);
  return '#' + (0x1000000 + rgb).toString(16).slice(1);
}

const positionsByLayout = new WeakMap();
function palettePositions(keys) {
  if (positionsByLayout.has(keys)) return positionsByLayout.get(keys);
  // Use physical cap centers so adjacent LEDs stay adjacent on ISO and wide boards.
  const points = keys.map(key => key.x + key.w / 2 + (key.y + (key.h ?? 1) / 2) * .18);
  const start = Math.min(...points), extent = Math.max(1, Math.max(...points) - start);
  const positions = [];
  keys.forEach((key, i) => { positions[key.index] = (points[i] - start) / extent; });
  positionsByLayout.set(keys, positions);
  return positions;
}

const colorFamilies = new WeakMap();

function closestFamily(hsv, families) {
  let closest = 0, distance = Infinity;
  for (let i = 0; i < families.length; i++) {
    const family = families[i];
    const difference = Math.abs(hsv.h - family.h);
    // Hue loses meaning in pale highlights. Let saturation distinguish a
    // cool white crest from a saturated blue tail, independent of brightness.
    const hue = Math.min(difference, 360 - difference) / 90;
    const error = Math.min(hsv.s, family.s) * hue * hue + (hsv.s - family.s) ** 2;
    if (error < distance) { closest = i; distance = error; }
  }
  return closest;
}

export function recolorEffectFrame(colors, config = {}, layout, sourceColors) {
  if (config.colorMode !== 'single' && config.colorMode !== 'colorful') return [...colors];
  const colorful = config.colorMode === 'colorful';
  const palette = config.palette ?? DEFAULT_EFFECT_PALETTE;
  // With one stop per original color, replace the actual color roles. It
  // keeps a candy cane's stripes distinct from its colored background and
  // lets an outbound spark use a different color from its returning sweep.
  let families;
  if (colorful && sourceColors?.length >= 2 && sourceColors.length === palette.length) {
    families = colorFamilies.get(sourceColors);
    if (!families) {
      families = sourceColors.map(hexToHsv);
      colorFamilies.set(sourceColors, families);
    }
  }
  const positions = colorful && !families && layout ? palettePositions(layout) : [];
  return colors.map((source, index) => {
    if (source.toLowerCase() === '#000000') return source;
    const hsv = hexToHsv(source);
    if (families) {
      const index = closestFamily(hsv, families);
      if (palette[index].toLowerCase() === sourceColors[index].toLowerCase()) return source;
      const intensity = Math.min(1, hsv.v / families[index].v);
      return scaleColor(palette[index], intensity);
    }
    const {h, s, v} = hsv;
    let color = config.color ?? '#ffffff';
    if (colorful) {
      const x = positions[index] ?? index / Math.max(1, colors.length - 1);
      // A monochrome drawing follows the keyboard gradient. Hue variation in
      // the source shifts its place on that gradient without moving its mask.
      const offset = Math.sin(h / 180 * Math.PI) * s * .20 * Math.sin(Math.PI * x);
      color = sampleEffectPalette(palette, x + offset);
    }
    return scaleColor(color, v);
  });
}

// Procedural effects provide the location of each color role in their own
// geometry (ring radius, flash head/tail, etc.). Their native envelopes and
// per-key overlap still run independently of the palette.
export function effectPointColor({colorMode, color = '#ffffff', palette = DEFAULT_EFFECT_PALETTE}) {
  if (!colorMode) return null;
  const packed = parseInt(color.slice(1),16);
  return (native, position) => {
    const rgb = colorMode === 'single' ? packed : parseInt(sampleEffectPalette(palette, position).slice(1), 16);
    const level = Math.max(...native) / 255;
    return [((rgb >>> 16) & 255) * level, ((rgb >>> 8) & 255) * level, (rgb & 255) * level];
  };
}
