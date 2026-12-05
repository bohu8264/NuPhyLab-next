import {scaleColor} from './color.mjs';
import {DEFAULT_EFFECT_PALETTE} from './effect-palette.mjs';
import {canvasCountForLayout} from './keyboard-models.mjs';
import {createDesignedKeyEffect, KEY_EFFECT_PRESETS} from './key-effects.mjs';

export const PRISM_CHASE = Object.freeze({
  id:'prism-chase', name:'追光接力', englishName:'Prism Chase',
  description:'键盘上亮起 5–8 个键。第一次按中，只有那颗灯换位置。再按中任一亮键，光从那里升到顶排并向两侧分开。',
  englishDescription:'Five to eight keys light up. Hit one and its light moves to another key. Hit any lit key again to send light up the keyboard and out along the top row.',
  palette:KEY_EFFECT_PRESETS.find(preset => preset.id === 'prism-relay').palette,
});

// Deal the targets onto typeable keys. System shortcuts and layer switches
// should never be required to finish a round.
const targetCode = /^(?:Key[A-Z]|Digit[0-9]|Numpad[0-9]|Space|Comma|Period|Slash|Semicolon|Quote|Minus|Equal|BracketLeft|BracketRight|Backquote|Backslash)$/;
const black = '#000000';

export class PrismChase {
  constructor(keys, random = Math.random) {
    this.count = canvasCountForLayout(keys);
    this.pool = keys.filter(key => targetCode.test(key.code));
    this.relay = createDesignedKeyEffect(keys, 'prism-relay');
    this.random = random;
    this.clear();
  }

  clear() {
    this.relay.clear();
    this.secondHit = false;
    const available = [...this.pool];
    // Leave a free destination even on a small custom layout.
    const count = Math.min(Math.max(0, available.length - 1), 5 + Math.floor(this.random() * 4));
    this.targets = [];
    for (let i = 0; i < count; i++) {
      const index = Math.floor(this.random() * available.length);
      this.targets.push(available.splice(index, 1)[0]);
    }
  }

  get activeWaves() { return this.relay.activeWaves; }
  get suggestedKey() { return this.activeWaves ? undefined : this.targets[0]?.code; }

  fire(code, now) {
    if (!Number.isFinite(now)) throw new Error('触发时钟无效');
    if (this.activeWaves) return false;
    const slot = this.targets.findIndex(key => key.code === code);
    if (slot < 0) return false;
    if (this.secondHit) return this.relay.fire(code, now);
    const available = this.pool.filter(key => !this.targets.includes(key));
    this.targets[slot] = available[Math.floor(this.random() * available.length)];
    this.secondHit = true;
    return true;
  }

  render(now, config = {}) {
    if (this.activeWaves) {
      const wave = this.relay.render(now, config);
      if (this.activeWaves) return wave;
      this.clear();
    }
    const palette = config.colorMode === 'single' ? [config.color ?? '#ffffff']
      : config.colorMode === 'colorful' ? config.palette ?? DEFAULT_EFFECT_PALETTE : PRISM_CHASE.palette;
    const visible = palette.map(color => scaleColor(color, (config.brightness ?? 100) / 100))
      .filter(color => color !== black);
    const frame = Array(this.count).fill(black);
    if (visible.length) this.targets.forEach((key, slot) => { frame[key.index] = visible[slot % visible.length]; });
    return frame;
  }
}

export function prismChaseThumbnail(keys, config = {}) {
  // A repeatable cover for saved works, independent of the live round.
  let seed = 75;
  const random = () => {
    seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0;
    return seed / 0x100000000;
  };
  return new PrismChase(keys, random).render(0, config);
}
