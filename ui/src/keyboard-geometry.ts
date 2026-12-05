import raw from './keyboard-geometry.json';
import {getLayoutForModel} from '../../shared/layout.mjs';
import type { Key } from './types';

type RegionalAir75 = 'air75-v3-iso' | 'air75-v3-jis';
export type KeyboardModelId = keyof typeof raw | RegionalAir75;
export type KeyRect = { x: number; y: number; w: number; h: number };
export type KeyboardControl = KeyRect & {
  id: string;
  kind: 'touch-strip' | 'air-module' | 'dial' | 'side-led';
  sourceIndices: readonly number[];
};
export type KeyboardGeometry = {
  modelId: string;
  title: string;
  family: 'air' | 'kick' | 'node';
  width: number;
  height: number;
  keys: Readonly<Record<string, KeyRect>>;
  keyCodes: Readonly<Record<string, string>>;
  controls: readonly KeyboardControl[];
  topSurface?: {
    width: number; height: number;
    dots: readonly { cx: number; cy: number; r: number }[];
    indicators?: readonly { cx: number; cy: number; r: number }[];
  };
};
/** index belongs to the app's scene model; the renderer never renumbers it. */
export type KeyboardLayoutKey = Key & { sourceIndex?: number };
function regionalAir75Geometry(modelId: RegionalAir75): KeyboardGeometry {
  const chassis = raw['air75-v3'] as KeyboardGeometry;
  const layout = getLayoutForModel(modelId);
  const pitchX = (chassis.width - 40) / Math.max(...layout.map(key => key.x + key.w));
  const pitchY = (chassis.height - 40) / 6;
  const keys: Record<string, KeyRect> = {};
  const keyCodes: Record<string, string> = {};
  for (const {index, code, x, y, w, h} of layout) {
    keys[index] = {x: 20 + x * pitchX, y: 22 + y * pitchY, w: w * pitchX - 5, h: h * pitchY - 6};
    keyCodes[index] = code;
  }
  return {...chassis, modelId, title: modelId.endsWith('iso') ? 'Air75 V3 ISO' : 'Air75 V3 JIS', keys, keyCodes};
}
export const keyboardGeometry = {
  ...(raw as Record<keyof typeof raw, KeyboardGeometry>),
  'air75-v3-iso': regionalAir75Geometry('air75-v3-iso'),
  'air75-v3-jis': regionalAir75Geometry('air75-v3-jis'),
};

/** Shared with surrounding panels/thumbnails; no key-count inference. */
export function keyboardAspectRatio(modelId: KeyboardModelId, geometry = keyboardGeometry[modelId]): string {
  return `${geometry.width}/${geometry.height}`;
}
/** A viewport wrapper can scroll at compact widths instead of shrinking legends below ~9px. */
export function keyboardInteractiveMinWidth(modelId: KeyboardModelId, geometry = keyboardGeometry[modelId]): number {
  return geometry.width * .58;
}

/** Prevent a stale board/layout pair from creating wrong interactive hit targets. */
export function layoutMatchesGeometry(modelId: string, layout: readonly KeyboardLayoutKey[], geometry: KeyboardGeometry): boolean {
  if (geometry.modelId !== modelId || !Number.isFinite(geometry.width) || !Number.isFinite(geometry.height)
      || geometry.width <= 0 || geometry.height <= 0 || layout.length !== Object.keys(geometry.keys).length) return false;
  const indices = new Set<number>();
  for (const key of layout) {
    const rect = geometry.keys[key.index];
    if (!rect || geometry.keyCodes[key.index] !== key.code || indices.has(key.index) || !Number.isSafeInteger(key.index) || key.index < 0) return false;
    if (![rect.x, rect.y, rect.w, rect.h].every(Number.isFinite) || rect.w <= 0 || rect.h <= 0
        || rect.x < 0 || rect.y < 0 || rect.x + rect.w > geometry.width || rect.y + rect.h > geometry.height) return false;
    indices.add(key.index);
  }
  return true;
}
