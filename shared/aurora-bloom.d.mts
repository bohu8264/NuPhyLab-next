import type {TriggerConfig} from './trigger.mjs';
import type {PresetKey} from './presets.mjs';

export const AURORA_BLOOM_PALETTE:readonly string[];
/** Duration of one press at the default speed. */
export const AURORA_BLOOM_DURATION_MS: number;
export const MAX_AURORA_BLOOMS: number;
export class AuroraBloom {
  constructor(keys: readonly PresetKey[]);
  fire(code: string, now: number): boolean;
  render(now: number, config?: Partial<TriggerConfig>): string[];
  clear(): void;
  readonly activeWaves: number;
}
export function auroraBloomThumbnail(keys: readonly PresetKey[], config?:Partial<TriggerConfig>): string[];
