import {getKeyboardProfile} from '../shared/keyboard-models.mjs';
import { blank, getLayoutModel, layout } from "../shared/layout.mjs";
import { DEFAULT_TRIGGER, createTypingEffect, validateTrigger } from "../shared/trigger.mjs";
import { validateColors } from "./storage.mjs";

// A trigger owns the lighting while armed, including any idle targets.
// The caller supplies a monotonic clock, keeping elapsed time independent of wall-clock changes.
export class TriggerEffect {
  constructor() {
    this.armed = false;
    this.flashing = false;
    this.completed = 0;
    this.config = { ...DEFAULT_TRIGGER };
    this.colors = blank();
    this.startedAt = 0;
    this.typingEffect = null;
  }
  start(colors, config = {}) {
    const nextColors = validateColors(colors);
    const nextConfig = validateTrigger(config);
    // The final HID slot has no measured key location; never illuminate it.
    for (const index of getKeyboardProfile(getLayoutModel()).unmappedIndices) nextColors[index] = "#000000";
    this.colors = nextColors;
    this.config = nextConfig;
    this.armed = true;
    this.flashing = false;
    this.completed = 0;
    this.startedAt = 0;
    this.typingEffect = createTypingEffect(layout, nextConfig.effect);
    return this.typingEffect?.render(0, nextConfig) ?? blank();
  }
  fire(now,code = this.config.code) {
    if (!this.armed || (!this.typingEffect && this.flashing)) return false;
    if (!Number.isFinite(now)) throw new Error("触发时钟无效");
    if (this.typingEffect && !this.typingEffect.fire(code, now)) return false;
    this.startedAt = now;
    this.flashing = this.typingEffect ? this.typingEffect.activeWaves > 0 : true;
    this.completed = 0;
    return true;
  }
  render(now) {
    if (this.armed && this.typingEffect) {
      const frame = this.typingEffect.render(now, this.config);
      this.flashing = this.typingEffect.activeWaves > 0;
      return frame;
    }
    if (!this.armed || !this.flashing) return blank();
    if (!Number.isFinite(now)) throw new Error("触发时钟无效");
    const elapsed = Math.max(0, now - this.startedAt);
    const { count, intervalMs } = this.config;
    this.completed = Math.min(count, Math.floor(elapsed / intervalMs));
    if (this.completed >= count) {
      this.flashing = false;
      return blank();
    }
    return elapsed % intervalMs < intervalMs / 2 ? [...this.colors] : blank();
  }
  cancel() {
    this.armed = false;
    this.flashing = false;
    this.completed = 0;
    this.startedAt = 0;
    this.typingEffect = null;
    return blank();
  }
  snapshot() {
    return {
      armed: this.armed,
      flashing: this.flashing,
      completed: this.completed,
      ...(this.typingEffect ? {activeWaves: this.typingEffect.activeWaves} : {}),
      config: { ...this.config },
    };
  }
}
