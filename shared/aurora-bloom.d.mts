import type {PresetKey} from './presets.mjs';

export const AURORA_BLOOM_DURATION_MS: number;
export const MAX_AURORA_BLOOMS: number;
export class AuroraBloom {
  constructor(keys: readonly PresetKey[]);
  fire(code: string, now: number): boolean;
  render(now: number, config?: {speed?: number; brightness?: number}): string[];
  clear(): void;
  readonly activeWaves: number;
}
export function auroraBloomThumbnail(keys: readonly PresetKey[]): string[];
