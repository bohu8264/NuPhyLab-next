import keys from "./trigger-keys.json" with { type: "json" };
import {KEY_EFFECT_PRESETS, createDesignedKeyEffect, designedKeyThumbnail, isDesignedKeyEffect} from './key-effects.mjs';
import {PrismChase, PRISM_CHASE, prismChaseThumbnail} from './prism-chase.mjs';
import {validateEffectPalette} from './effect-palette.mjs';
import {TypingCross, typingCrossThumbnail} from './typing-cross.mjs';
import {AuroraBloom, auroraBloomThumbnail} from './aurora-bloom.mjs';
import {canvasCountForLayout} from './keyboard-models.mjs';
import {applyArtworkAppearance} from './render-animation.mjs';

export const DEFAULT_TRIGGER = Object.freeze({
  code: "Space",
  count: 3,
  intervalMs: 600,
});
export const TRIGGER_KEYS = Object.freeze(keys.map((key) => Object.freeze({ ...key })));
export const TYPING_KEYS = Object.freeze([...TRIGGER_KEYS,
  {code:'CapsLock',label:'Caps',keyCode:57},
  {code:'ShiftLeft',label:'Shift',keyCode:56},{code:'ShiftRight',label:'Shift',keyCode:60},
  {code:'ControlLeft',label:'Ctrl',keyCode:59},{code:'ControlRight',label:'Ctrl',keyCode:62},
  {code:'AltLeft',label:'Opt',keyCode:58},{code:'AltRight',label:'Opt',keyCode:61},
  {code:'MetaLeft',label:'Cmd',keyCode:55},{code:'MetaRight',label:'Cmd',keyCode:54},
  {code:'Fn',label:'Fn',keyCode:63},{code:'PrintScreen',label:'Print',keyCode:105},
  {code:'ScrollLock',label:'ScrLk',keyCode:107},{code:'Pause',label:'Pause',keyCode:113},
].map(key=>Object.freeze({...key})));
const codes = new Set(TRIGGER_KEYS.map((key) => key.code));
// Lighting positions are macOS virtual key codes, except for a dedicated
// HID-only positions, encoded as (HID usage page << 16) | usage.
export const keyLightInputs = Object.freeze([
  ...TYPING_KEYS,
  Object.freeze({code:'LaunchCalculator', label:'Calc', keyCode:0x0c0192}),
  ...[
    ['IntlBackslash', 'ISO', 0x0a], ['IntlYen', '¥', 0x5d], ['IntlRo', 'ろ', 0x5e],
    ['NonConvert', '無変換', 0x07008b], ['Convert', '変換', 0x07008a], ['KanaMode', 'かな', 0x070088],
    ['NumLock', 'Num', 0x47],
    ['NumpadDivide', '/', 0x4b], ['NumpadMultiply', '*', 0x43],
    ['NumpadSubtract', '-', 0x4e], ['NumpadAdd', '+', 0x45],
    ['NumpadDecimal', '.', 0x41], ['NumpadEnter', 'Enter', 0x4c],
    ['Numpad0', '0', 0x52], ['Numpad1', '1', 0x53], ['Numpad2', '2', 0x54],
    ['Numpad3', '3', 0x55], ['Numpad4', '4', 0x56], ['Numpad5', '5', 0x57],
    ['Numpad6', '6', 0x58], ['Numpad7', '7', 0x59], ['Numpad8', '8', 0x5b], ['Numpad9', '9', 0x5c],
  ].map(([code, label, keyCode]) => Object.freeze({code, label, keyCode})),
]);

export function isTypingTrigger(config) {
  return config?.effect === 'cross' || config?.effect === 'aurora-bloom' || config?.effect === PRISM_CHASE.id || isDesignedKeyEffect(config?.effect);
}

export function typingEffectDescription(effect) {
  if (effect === PRISM_CHASE.id) return PRISM_CHASE.description;
  if (effect === 'cross') return '按任意键，从对应位置向横纵扩散。';
  if (effect === 'aurora-bloom') return '按任意键，从对应位置荡开极光。';
  return KEY_EFFECT_PRESETS.find(design => design.id === effect)?.description;
}

export function createTypingEffect(layout, effect) {
  if (effect === PRISM_CHASE.id) return new PrismChase(layout);
  if (effect === 'cross') return new TypingCross(layout);
  if (effect === 'aurora-bloom') return new AuroraBloom(layout);
  return createDesignedKeyEffect(layout, effect);
}

export function typingEffectThumbnail(layout, config) {
  if (config?.effect === PRISM_CHASE.id) return prismChaseThumbnail(layout, config);
  if (config?.effect === 'cross') return typingCrossThumbnail(layout, config);
  if (config?.effect === 'aurora-bloom') {
    if (config.colorMode) return auroraBloomThumbnail(layout, config);
    return applyArtworkAppearance(auroraBloomThumbnail(layout), {brightness:config.brightness});
  }
  if (isDesignedKeyEffect(config?.effect)) return designedKeyThumbnail(layout, config);
  return Array(canvasCountForLayout(layout)).fill('#000000');
}

export function typingKeysForTrigger(config) {
  return isTypingTrigger(config) ? keyLightInputs : TYPING_KEYS;
}

// macOS and WebKit may describe a top-row press by the keycap's action.
// Direct positions win on boards with their own dedicated key for that action.
const typingKeyAliases = new Map(Object.entries({
  F13: 'PrintScreen', F14: 'ScrollLock', F15: 'Pause',
  BrightnessDown: 'F1', BrightnessUp: 'F2',
  MissionControl: 'F3', LaunchMissionControl: 'F3',
  BrowserSearch: 'F4', Spotlight: 'F4', Dictation: 'F5', DoNotDisturb: 'F6',
  MediaTrackPrevious: 'F7', MediaPreviousTrack: 'F7', MediaPlayPause: 'F8',
  MediaTrackNext: 'F9', MediaNextTrack: 'F9',
  AudioVolumeMute: 'F10', AudioVolumeDown: 'F11', AudioVolumeUp: 'F12',
  VolumeMute: 'F10', VolumeDown: 'F11', VolumeUp: 'F12',
}));

export function resolveTypingKeyCode(code, layout) {
  if (layout.some(key => key.code === code)) return code;
  const alias = typingKeyAliases.get(code);
  return alias && layout.some(key => key.code === alias) ? alias : null;
}

export function validateTrigger(input = {}) {
  if (!input || typeof input !== "object" || Array.isArray(input))
    throw new Error("按键触发设置格式无效");
  for (const key of Object.keys(input))
    if (!["code", "count", "intervalMs", "effect", "color", "colorMode", "palette", "speed", "brightness"].includes(key))
      throw new Error("不支持的按键触发设置项：" + key);
  const config = { ...DEFAULT_TRIGGER, ...input };
  const typing = isTypingTrigger(config);
  if (config.effect !== undefined && !typing) throw new Error('不支持的按键触发灯效');
  if (config.colorMode !== undefined && (!typing || !['single','colorful'].includes(config.colorMode)))
    throw new Error('不支持的触发颜色模式');
  if (config.palette !== undefined) {
    if (!config.colorMode) throw new Error('请先选择触发颜色模式');
    config.palette = validateEffectPalette(config.palette);
  }
  if (config.effect === 'cross' || config.colorMode === 'single') config.color ??= '#ffffff';
  if (config.color !== undefined && (config.effect === 'cross' || config.colorMode)) {
    if (typeof config.color !== 'string' || !/^#[0-9a-f]{6}$/i.test(config.color))
      throw new Error('触发颜色必须是有效的 RGB 颜色');
    config.color = config.color.toLowerCase();
  } else if (config.color !== undefined || (!typing && config.speed !== undefined)) {
    throw new Error('此触发效果不支持颜色或速度设置');
  }
  if (typing) {
    config.speed ??= 4;
    if (!Number.isFinite(config.speed) || config.speed < 1 || config.speed > 10)
      throw new Error('触发速度应在 1–10 之间');
  }
  if (config.brightness !== undefined) {
    if (!typing || config.effect === 'cross' && !config.colorMode)
      throw new Error("不支持的按键触发设置项：brightness");
    if (!Number.isFinite(config.brightness) || config.brightness < 0 || config.brightness > 100)
      throw new Error("作品亮度应在 0–100 之间");
  }
  if (!codes.has(config.code)) throw new Error("请选择支持的触发按键");
  if (!Number.isInteger(config.count) || config.count < 1 || config.count > 20)
    throw new Error("闪烁次数应为 1–20 次");
  if (!Number.isInteger(config.intervalMs) || config.intervalMs < 200 || config.intervalMs > 2000)
    throw new Error("每次闪烁时长应为 200–2000 毫秒");
  return config;
}

// Keep the saved trigger settings intact and apply artwork appearance on playback.
export function triggerPlaybackConfig(input, animation = {}) {
  const config = validateTrigger(input);
  if (config.effect === 'cross' && !config.colorMode)
    return {...config, color: applyArtworkAppearance([config.color], animation)[0]};
  if (isTypingTrigger(config) && animation.brightness !== undefined)
    return validateTrigger({...config, brightness: (config.brightness ?? 100) * animation.brightness / 100});
  return config;
}

export function typingEffectHasLight(config) {
  if (!isTypingTrigger(config) || config.brightness === 0) return false;
  if (config.colorMode === 'colorful') return !config.palette || config.palette.some(c => c.toLowerCase() !== '#000000');
  return !((config.colorMode === 'single' || config.effect === 'cross') && config.color?.toLowerCase() === '#000000');
}
