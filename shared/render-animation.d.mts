import type {AirPaintMotion, AirPaintRange} from './air-paint-motion.mjs';
export type AnimationDefinition = {
  effect?: "static" | "move" | "pulse" | "wave" | "frames";
  direction?: "left" | "right" | "up" | "down";
  speed?: number;
  loop?: boolean;
  hueShift?: number;
  colorOverride?: string;
  colorMode?: "single" | "colorful";
  color?: string;
  palette?: string[];
  brightness?: number;
  airPaint?: AirPaintMotion;
  frameBlend?: true;
  frames?: readonly { colors: readonly string[]; duration: number; airPaintRange?: AirPaintRange }[];
};

export function scaleColor(hex: string, scale: number): string;

export function applyHueShift(colors: readonly string[], degrees?: number): string[];

type LayoutKey = { index: number; x: number; y: number; w: number };
export function applyArtworkAppearance(colors: readonly string[], animation?: AnimationDefinition, keyboardLayout?: readonly LayoutKey[]): string[];

export function renderAnimation(
  colors: readonly string[],
  animation: AnimationDefinition,
  elapsed: number,
  keyboardLayout?: readonly { index: number; x: number; y: number; w: number }[],
): string[];

export function animationDuration(animation: AnimationDefinition, keyboardLayout?: readonly LayoutKey[]): number;
