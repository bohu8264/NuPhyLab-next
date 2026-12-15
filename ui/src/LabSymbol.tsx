import type {ReactNode} from 'react';
import type {FeatureId} from '../../shared/sidebar-features.mjs';

type SymbolName = FeatureId | 'features' | 'device' | 'settings';
// A common 24 point grid. Opaque cut-outs keep details crisp on translucent controls.
const shapes: Record<SymbolName, ReactNode> = {
  studio: <>
    <path className="plate" d="M8.3 16.7c0-2.8-3.4-3.8-3.4-8A7.1 7.1 0 0 1 19.1 9c0 4-3.4 5.2-3.4 7.7z"/>
    <path className="cut" d="M12 16.3v-4.6L9.5 9.3M12 11.7l2.5-2.4"/>
    <path d="M9.2 19.5h5.6M11 22h2"/>
  </>,
  library: <>
    <path className="plate" d="M2 6.6A2.6 2.6 0 0 1 4.6 4h4c2 0 2.5 2.7 4.6 2.7h6.2A2.6 2.6 0 0 1 22 9.3v8.1a2.6 2.6 0 0 1-2.6 2.6H4.6A2.6 2.6 0 0 1 2 17.4z"/>
    <path className="cut" d="M2.8 10h18.4"/>
  </>,
  codex: <>
    <path className="plate" d="M6.7 18.9c-2.8-.5-4.7-2.3-4.7-5v-5C2 5.6 4.1 3.5 7.5 3.5h9C19.9 3.5 22 5.6 22 9v4.8c0 3.1-2.2 5.3-5.7 5.3H12l-5.3 3z"/>
    <path d="M12 5.9c.7 3.6 1.7 4.5 5.1 5.2-3.4.7-4.4 1.6-5.1 5.1-.7-3.5-1.7-4.4-5.1-5.1 3.4-.7 4.4-1.6 5.1-5.2Z" fill="var(--symbol-detail,currentColor)" stroke="none"/>
  </>,
  'key-buddy': <>
    <path className="plate" d="M3.7 9.4 3.6 4c0-1 .5-1.3 1.4-.8l4.2 2.7a13 13 0 0 1 5.6 0L19 3.2c.9-.5 1.4-.2 1.4.8l-.1 5.4C24.1 16 19 21 12 21S-.1 16 3.7 9.4Z"/>
    <path className="cut" strokeWidth="2.25" d="M8 11.7v1.4m8-1.4v1.4"/>
    <path className="cut" strokeWidth="1.35" d="m11.2 15 1.6 0-.8.8z"/>
  </>,
  game: <>
    <path className="plate" d="M3.8 8.4c.8-2.4 2.4-3.6 5.2-3.2l3 .4 3-.4c2.8-.4 4.4.8 5.2 3.2l1.9 7.3c.8 3.7-2.7 5.2-4.9 2.6L15 15.6H9l-2.2 2.7c-2.2 2.6-5.7 1.1-4.9-2.6z"/>
    <path className="cut" d="M6 10.4h4m-2-2v4m7-1.1v.1m2.5-2v.1"/>
  </>,
  'typing-sounds': <path strokeWidth="2.3" d="M2.5 11v2m3.8-6v10m3.8-14v18m3.8-12v6m3.8-10v14m3.8-9v4"/>,
  music: <>
    <path d="M8.5 17.8V6.4L20 3v12.3M8.5 9.6 20 6.2" strokeWidth="2"/>
    <g fill="currentColor" stroke="none"><ellipse cx="6" cy="18.3" rx="3.6" ry="3"/><ellipse cx="17.4" cy="15.6" rx="3.6" ry="3"/></g>
  </>,
  'selection-question': <>
    <path d="M3 8V6a3 3 0 0 1 3-3h2m8 0h2a3 3 0 0 1 3 3v2M3 16v2a3 3 0 0 0 3 3h2m13-5v2a3 3 0 0 1-3 3h-2M6 12h12"/>
  </>,
  'voice-input': <>
    <rect x="8" y="2" width="8" height="13" rx="4" className="plate"/>
    <path d="M4.6 10.8a7.4 7.4 0 0 0 14.8 0M12 18.3V22"/>
  </>,
  'drag-convert': <>
    <path d="M2.5 15V6A2.5 2.5 0 0 1 5 3.5h10M12 20.5l-3-3 3-3m6-1 3-3-3-3M9 17.5h10m2-7H11"/>
  </>,
  'dock-scenes': <>
    <rect x="2" y="4" width="20" height="16" rx="4" className="plate"/>
    <path className="cut" d="M8 5v14m5-3h4"/>
  </>,
  'screen-awareness': <>
    <path d="M2 12s3.8-7.2 10-7.2S22 12 22 12s-3.8 7.2-10 7.2S2 12 2 12Z"/>
    <circle cx="12" cy="12" r="3.5" fill="currentColor" stroke="none"/>
  </>,
  'phone-trackpad': <>
    <rect className="plate" x="5.5" y="1.8" width="13" height="20.4" rx="3.4"/>
    <path className="cut" d="M10 19.3h4M9.5 8.3l.4 6.5 2-1.7 2.4-.4z"/>
  </>,
  'control-deck': <>
    <rect x="2.5" y="3" width="19" height="18" rx="4" className="plate"/><path className="cut" d="M3.5 10h17M11 10v10"/>
  </>,
  'desktop-shelf': <>
    <path className="plate" d="m2 8 10-5 10 5-10 5z"/><path d="m2 12.3 10 5 10-5M2 16.6l10 5 10-5"/>
  </>,
  'smart-clipboard': <>
    <path className="plate" d="M7.5 4.5h-1a2 2 0 0 0-2 2v13a2 2 0 0 0 2 2h11a2 2 0 0 0 2-2v-13a2 2 0 0 0-2-2h-1"/>
    <rect x="8" y="2.4" width="8" height="4" rx="1.6"/>
    <path className="cut" d="M8.5 11.5h7m-7 4h5"/>
  </>,
  'screen-replay': <path d="M3.2 10a9 9 0 1 1 1.1 7M2.6 5v5h5M12 7.5V12l3.3 2"/>,
  'color-picker': <>
    <path className="plate" d="M11.7 7.7 15.9 3c2.8-2.8 7.7 1.8 4.7 4.7L16 12.2z"/><path d="m10.2 6.3 7.5 7.5m-6.3-6.2L4 15l-1.5 6.4L9 20l7.4-7.5"/>
  </>,
  'keyboard-pocket': <>
    <rect className="plate" x="2.5" y="4" width="19" height="16.5" rx="3.5"/>
    <path className="cut" d="M3.5 9.1h17m-11 4.1h5"/>
  </>,
  features: <g className="plate">
    <rect x="2.7" y="2.7" width="7.5" height="7.5" rx="2.4"/><rect x="13.8" y="2.7" width="7.5" height="7.5" rx="2.4"/>
    <rect x="2.7" y="13.8" width="7.5" height="7.5" rx="2.4"/><rect x="13.8" y="13.8" width="7.5" height="7.5" rx="2.4"/>
  </g>,
  device: <>
    <rect x="1.5" y="4.4" width="21" height="15.2" rx="3.5" className="plate"/>
    <path className="cut" strokeWidth="2" d="M6 8.8h.01m4 0h.01m4 0h.01m4 0h.01M8 12h.01M12 12h.01M16 12h.01M8 15.4h8"/>
  </>,
  settings: <>
    <path d="M9.8 3.9 10.6 2h2.8l.8 1.9 2 .9 2-.8 2 2-.8 2 .9 2 1.7.7v2.7l-1.9.8-.9 2 .8 2-2 2-2-.8-2 .9-.7 1.7h-2.7l-.8-1.9-2-.9-2 .8-2-2 .8-2-.9-2-1.7-.7v-2.7l1.9-.8.9-2-.8-2 2-2 2 .8z" className="plate"/>
    <circle className="cut" cx="12" cy="12" r="3.7"/>
  </>,
};

export function LabSymbol({name,size=20}:{name:SymbolName;size?:number}) {
  return <svg width={size} height={size} className="lab-symbol" viewBox="0 0 24 24" aria-hidden="true"
    stroke="currentColor" fill="none" strokeWidth="1.75" strokeLinecap="round" strokeLinejoin="round">{shapes[name]}</svg>;
}

