import type { CSSProperties } from "react";
export function rangeStyle(value: number, min = 0, max = 100, color = "#1d1d1f"): CSSProperties {
  const fraction = max > min && Number.isFinite(value) ? Math.max(0, Math.min(1, (value-min)/(max-min))) : 0;
  return { "--range-progress": (fraction*100)+"%", "--range-ink":color } as CSSProperties;
}
