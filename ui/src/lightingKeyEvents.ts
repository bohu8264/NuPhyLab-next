import { resolveTypingKeyCode } from "../../shared/trigger.mjs";
import type { Key } from "./types";

type LightKeyPress = {
  target: EventTarget | null;
  modified: boolean;
  composing: boolean;
};
type NativePress = {code?:string; modified?:boolean; timeMs?:number; aliasKeyCode?:number; shared?:boolean;
  factorySearch?:{commandTimeMs:number; spaceTimeMs:number}};
type PreviewWindow = Window & {
  nuphyFactorySearchLightActive?: boolean;
  nuphyISOLightActive?: boolean;
  webkit?: {messageHandlers?: {typingLightPreview?: {postMessage: (value: {active:boolean}) => Promise<unknown>}}};
};
const functionKey = /^F(?:[1-9]|1[0-2])$/;
export const isFunctionLightKey = (code?: string) => Boolean(code && functionKey.test(code));
const nativePositions = new Set(['LaunchCalculator', 'NonConvert', 'Convert', 'KanaMode']);
const nativeKey = (code: string) => isFunctionLightKey(code) || nativePositions.has(code);
const isoSessionCodes: Readonly<Record<string, number>> = {Backquote:50, IntlBackslash:10};
const extendedPosition: Readonly<Record<string, number>> = {
  F13:105, PrintScreen:105, F14:107, ScrollLock:107, F15:113, Pause:113,
};

const deliverySkewMs = 45;
const factoryComponentSkewMs = 10;
const factoryFallbackMs = 40;
type Sample = {code:string|null; time:number; alias?:number};
function matchTime(a: Sample, b: Sample) {
  if (a.code !== b.code && (a.alias === undefined || a.alias !== b.alias)) return Infinity;
  return Math.abs(a.time - b.time);
}
function takeMatch<T extends Sample>(list:T[], sample:Sample, withinMs = deliverySkewMs) {
  let index = -1, nearest = Infinity;
  for (let i=0; i<list.length; i++) {
    const delta = matchTime(list[i], sample);
    if (delta < nearest && delta <= withinMs) {nearest = delta; index = i;}
  }
  return index >= 0 ? list.splice(index, 1)[0] : undefined;
}

let observerCount = 0;
function setNativeObservation(active: boolean) {
  const handler = (window as PreviewWindow).webkit?.messageHandlers?.typingLightPreview;
  if (handler) void Promise.resolve(handler.postMessage({active})).catch(() => {});
}

// Pair only across sources. A second physical press received from the same
// source always gets its own wave, even during the pairing interval.
export function watchLightingKeys(layout: Key[], receive: (code: string, press: LightKeyPress) => void, observeFunctionRow: boolean, configuredCode?: string) {
  const domSamples: Sample[] = [], nativeSamples: Sample[] = [];
  const deferred: (Sample & {timer:number})[] = [];
  const factoryAliases: Sample[] = [], factoryDelivered: Sample[] = [];
  const factoryPending: (Sample & {timer:number; deliver:()=>void})[] = [];
  let factorySearchActive = (window as PreviewWindow).nuphyFactorySearchLightActive === true;
  const isoLayout = layout.some(key => key.code === 'IntlBackslash');
  let isoActive = isoLayout && (window as PreviewWindow).nuphyISOLightActive === true;
  let observing = false;
  const clearFactory = (deliver:boolean) => {
    factoryAliases.length = factoryDelivered.length = 0;
    for (const part of factoryPending.splice(0)) {
      window.clearTimeout(part.timer);
      if (deliver && !document.hidden) part.deliver();
    }
  };
  const onCalibration = (event:Event) => {
    const calibration = (event as CustomEvent<{active:boolean; iso?:boolean}>).detail;
    factorySearchActive = calibration?.active === true;
    isoActive = isoLayout && calibration?.iso === true;
    if (!factorySearchActive) clearFactory(true);
  };
  const forget = () => {
    clearFactory(false);
    domSamples.length = nativeSamples.length = 0;
    for (const pending of deferred) window.clearTimeout(pending.timer);
    deferred.length = 0;
  };
  const updateObservation = () => {
    const wanted = observeFunctionRow && !document.hidden && Boolean((window as PreviewWindow).webkit?.messageHandlers?.typingLightPreview);
    if (wanted === observing) return;
    observing = wanted;
    if (wanted) {
      if (++observerCount === 1) setNativeObservation(true);
    } else {
      forget();
      if (--observerCount === 0) setNativeObservation(false);
    }
  };
  const onKeyboard = (event: KeyboardEvent) => {
    if (document.hidden || event.repeat || event.defaultPrevented) return;
    const raw = event.code && event.code !== 'Unidentified' ? event.code : event.key;
    if (!raw) return;
    const position = resolveTypingKeyCode(raw, layout);
    const code = raw === configuredCode ? raw : position || (event.key ? resolveTypingKeyCode(event.key, layout) : null);
    const alias = extendedPosition[raw] ?? (isoActive ? isoSessionCodes[raw] : undefined);
    if (!code && !alias) return;
    const press = {target:event.target, modified:event.altKey || event.ctrlKey || event.metaKey || event.shiftKey, composing:event.isComposing};
    const time = event.timeStamp > 0 && Number.isFinite(window.performance.timeOrigin)
      ? window.performance.timeOrigin + event.timeStamp : Date.now();
    const sample = {code, time, alias};
    const exactSingle = Boolean(configuredCode && isFunctionLightKey(configuredCode));
    // A calibrated Air75 can report its search key as left Command + Space.
    // Either edge can arrive first, so Space may not have its modifier flag yet.
    // This delays only the lighting callback, never the system's key event.
    if (observing && factorySearchActive && !configuredCode && (code === 'MetaLeft' || code === 'Space')) {
      if (takeMatch(factoryAliases, sample, factoryComponentSkewMs)) return;
      const part = {...sample, timer:0, deliver:() => receive(code, press)};
      part.timer = window.setTimeout(() => {
        factoryPending.splice(factoryPending.indexOf(part), 1);
        if (!document.hidden) {
          factoryDelivered.push(sample);
          if (factoryDelivered.length > 32) factoryDelivered.shift();
          part.deliver();
        }
      }, factoryFallbackMs);
      factoryPending.push(part);
      return;
    }
    if (observing && (alias || (code && nativeKey(code)))) {
      if (takeMatch(nativeSamples, sample)) return;
      // F13–F15 share virtual codes with Print/ScrLk/Pause. A media report
      // may also belong to a knob. Wait for physical identity on single-F rules.
      if (alias || (exactSingle && code === configuredCode)) {
        const pending = {...sample, timer:0};
        pending.timer = window.setTimeout(() => {
          deferred.splice(deferred.indexOf(pending), 1);
          if (code && (!exactSingle || raw === configuredCode) && !document.hidden) receive(code, press);
        }, deliverySkewMs);
        deferred.push(pending);
        return;
      }
      domSamples.push(sample);
      if (domSamples.length > 32) domSamples.shift();
    }
    if (code && (!exactSingle || raw === configuredCode)) receive(code, press);
  };
  const onNative = (event: Event) => {
    const press = (event as CustomEvent<NativePress>).detail;
    if (!observing || !press?.code || !(nativeKey(press.code) || (isoActive && isoSessionCodes[press.code]))) return;
    const code = press.code === configuredCode ? press.code : resolveTypingKeyCode(press.code, layout);
    if (!code) return;
    if (code === 'F4' && press.factorySearch) {
      if (configuredCode || !factorySearchActive) return;
      const {commandTimeMs, spaceTimeMs} = press.factorySearch;
      if (!Number.isFinite(commandTimeMs) || !Number.isFinite(spaceTimeMs)) return;
      const parts = [{code:'MetaLeft', time:commandTimeMs}, {code:'Space', time:spaceTimeMs}];
      // A stalled native callback cannot replace light already seen. Leave the
      // ordinary pair intact instead of adding a third origin after the fact.
      if (parts.some(part => factoryDelivered.some(seen => matchTime(seen, part) <= factoryComponentSkewMs))) return;
      for (const part of parts) {
        const pending = takeMatch(factoryPending, part, factoryComponentSkewMs);
        if (pending) window.clearTimeout(pending.timer);
        else {
          factoryAliases.push(part);
          if (factoryAliases.length > 32) factoryAliases.shift();
        }
      }
      receive(code, {target:document.activeElement, modified:press.modified === true, composing:false});
      return;
    }
    const time = typeof press.timeMs === 'number' && Number.isFinite(press.timeMs) ? press.timeMs : Date.now();
    const sample = {code, time, alias:press.aliasKeyCode};
    const pending = takeMatch(deferred, sample);
    if (pending) {
      window.clearTimeout(pending.timer);
    } else {
      if (takeMatch(domSamples, sample)) return;
      nativeSamples.push(sample);
      if (nativeSamples.length > 32) nativeSamples.shift();
    }
    if (configuredCode && press.shared) return;
    receive(code, {target:document.activeElement, modified:press.modified === true, composing:false});
  };
  window.addEventListener('keydown', onKeyboard);
  if (observeFunctionRow) {
    window.addEventListener('nuphylab:typing-light-factory-search', onCalibration);
    window.addEventListener('nuphylab:typing-light-key', onNative);
    document.addEventListener('visibilitychange', updateObservation);
    updateObservation();
  }
  return () => {
    forget();
    window.removeEventListener('keydown', onKeyboard);
    if (observeFunctionRow) {
      window.removeEventListener('nuphylab:typing-light-factory-search', onCalibration);
      window.removeEventListener('nuphylab:typing-light-key', onNative);
      document.removeEventListener('visibilitychange', updateObservation);
      if (observing && --observerCount === 0) setNativeObservation(false);
    }
  };
}
