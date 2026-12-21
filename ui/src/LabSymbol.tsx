import type {ReactNode} from 'react';
import type {FeatureId} from '../../shared/sidebar-features.mjs';

type SymbolName = FeatureId | 'features' | 'device' | 'settings';
// One outline per feature. Selection is indicated by the navigation control.
const shapes: Record<SymbolName, ReactNode> = {
  studio: <>
    <path d="M8.3 16.7c0-2.8-3.4-3.8-3.4-8A7.1 7.1 0 0 1 19.1 9c0 4-3.4 5.2-3.4 7.7z"/>
    <path d="M12 16.3v-4.6L9.5 9.3M12 11.7l2.5-2.4"/>
    <path d="M9.2 19.5h5.6M11 22h2"/>
  </>,
  library: <>
    <path d="M2 6.6A2.6 2.6 0 0 1 4.6 4h4c2 0 2.5 2.7 4.6 2.7h6.2A2.6 2.6 0 0 1 22 9.3v8.1a2.6 2.6 0 0 1-2.6 2.6H4.6A2.6 2.6 0 0 1 2 17.4z"/>
    <path d="M2.8 10h18.4"/>
  </>,
  codex: <>
    <path d="M6.7 18.9c-2.8-.5-4.7-2.3-4.7-5v-5C2 5.6 4.1 3.5 7.5 3.5h9C19.9 3.5 22 5.6 22 9v4.8c0 3.1-2.2 5.3-5.7 5.3H12l-5.3 3z"/>
    <path d="M12 6.8Q12.6 10.4 16.4 11Q12.6 11.6 12 15.3Q11.4 11.6 7.6 11Q11.4 10.4 12 6.8Z" strokeWidth="1.55"/>
  </>,
  'egg-one': <>
    <path d="M12 2C7.8 2 4.1 9.2 4.1 14.2a7.9 7.9 0 1 0 15.8 0C19.9 9.2 16.2 2 12 2Z"/>
    <path d="M4.7 13.9 8 11l3.5 3.5 3.6-3.5 4.3 3.1"/>
  </>,
  'key-buddy': <>
    <path d="M7.5 4.5h9c2.3 0 3.6 1.2 4 3.6l1.1 8c.3 2.2-1.2 3.9-3.5 3.9H5.9c-2.3 0-3.8-1.7-3.5-3.9l1.1-8c.4-2.4 1.7-3.6 4-3.6Z"/>
    <path d="M8.6 9.4v1.5m6.8-1.5v1.5M9 14.3q3 3.2 6 0"/>
  </>,
  game: <>
    <path d="M3.8 8.4c.8-2.4 2.4-3.6 5.2-3.2l3 .4 3-.4c2.8-.4 4.4.8 5.2 3.2l1.9 7.3c.8 3.7-2.7 5.2-4.9 2.6L15 15.6H9l-2.2 2.7c-2.2 2.6-5.7 1.1-4.9-2.6z"/>
    <path d="M6 10.4h4m-2-2v4m7-1.1v.1m2.5-2v.1"/>
  </>,
  'typing-sounds': <path d="M2.5 11v2m3.8-6v10m3.8-14v18m3.8-12v6m3.8-10v14m3.8-9v4"/>,
  music: <>
    <path d="M8.5 18V6.5L20 3.2v11.5"/>
    <ellipse cx="5.5" cy="18" rx="3" ry="2.7"/><ellipse cx="17" cy="14.7" rx="3" ry="2.7"/>
  </>,
  'selection-question': <>
    <path d="M3 8V6a3 3 0 0 1 3-3h2m8 0h2a3 3 0 0 1 3 3v2M3 16v2a3 3 0 0 0 3 3h2m13-5v2a3 3 0 0 1-3 3h-2M6 12h12"/>
  </>,
  'voice-input': <>
    <rect x="8" y="2" width="8" height="13" rx="4"/>
    <path d="M4.6 10.8a7.4 7.4 0 0 0 14.8 0M12 18.3V22"/>
  </>,
  'drag-convert': <>
    <path d="M2.5 15V6A2.5 2.5 0 0 1 5 3.5h10M12 20.5l-3-3 3-3m6-1 3-3-3-3M9 17.5h10m2-7H11"/>
  </>,
  'dock-scenes': <>
    <rect x="2" y="4" width="20" height="16" rx="4"/>
    <path d="M8 5v14m5-3h4"/>
  </>,
  'screen-awareness': <>
    <path d="M2 12s3.8-7.2 10-7.2S22 12 22 12s-3.8 7.2-10 7.2S2 12 2 12Z"/>
    <circle cx="12" cy="12" r="3.2"/>
  </>,
  'phone-trackpad': <>
    <rect x="5.5" y="1.8" width="13" height="20.4" rx="3.4"/>
    <path d="M10 19.2h4M9.5 6.7l5.8 5.1-3.1.3-1.8 2.5z"/>
  </>,
  'control-deck': <>
    <rect x="2.5" y="3" width="19" height="18" rx="4"/><path d="M3.5 10h17M11 10v10"/>
  </>,
  'desktop-shelf': <>
    <path d="m2 8 10-5 10 5-10 5z"/><path d="m2 12.3 10 5 10-5M2 16.6l10 5 10-5"/>
  </>,
  'smart-clipboard': <>
    <path d="M7.5 4.5h-1a2 2 0 0 0-2 2v13a2 2 0 0 0 2 2h11a2 2 0 0 0 2-2v-13a2 2 0 0 0-2-2h-1"/>
    <rect x="8" y="2.4" width="8" height="4" rx="1.6"/>
    <path d="M8.5 11.5h7m-7 4h5"/>
  </>,
  'screen-replay': <path d="M3.2 10a9 9 0 1 1 1.1 7M2.6 5v5h5M12 7.5V12l3.3 2"/>,
  'color-picker': <>
    <path d="M11.7 7.7 15.9 3c2.8-2.8 7.7 1.8 4.7 4.7L16 12.2z"/><path d="m10.2 6.3 7.5 7.5m-6.3-6.2L4 15l-1.5 6.4L9 20l7.4-7.5"/>
  </>,
  'keyboard-pocket': <>
    <rect x="2.5" y="4" width="19" height="16.5" rx="3.5"/>
    <path d="M3.5 9.1h17m-11 4.1h5"/>
  </>,
  features: <g>
    <rect x="2.7" y="2.7" width="7.5" height="7.5" rx="2.4"/><rect x="13.8" y="2.7" width="7.5" height="7.5" rx="2.4"/>
    <rect x="2.7" y="13.8" width="7.5" height="7.5" rx="2.4"/><rect x="13.8" y="13.8" width="7.5" height="7.5" rx="2.4"/>
  </g>,
  device: <>
    <rect x="1.5" y="4.4" width="21" height="15.2" rx="3.5"/>
    <path strokeWidth="2" d="M6 8.8h.01m4 0h.01m4 0h.01m4 0h.01M8 12h.01M12 12h.01M16 12h.01M8 15.4h8"/>
  </>,
  settings: <>
    <path d="M9.8 3.9 10.6 2h2.8l.8 1.9 2 .9 2-.8 2 2-.8 2 .9 2 1.7.7v2.7l-1.9.8-.9 2 .8 2-2 2-2-.8-2 .9-.7 1.7h-2.7l-.8-1.9-2-.9-2 .8-2-2 .8-2-.9-2-1.7-.7v-2.7l1.9-.8.9-2-.8-2 2-2 2 .8z"/>
    <circle cx="12" cy="12" r="3.7"/>
  </>,
};

export function LabSymbol({name,size=20}:{name:SymbolName;size?:number}) {
  return <svg width={size} height={size} className="lab-symbol" viewBox="0 0 24 24" aria-hidden="true"
    stroke="currentColor" fill="none" strokeWidth="1.75" strokeLinecap="round" strokeLinejoin="round">{shapes[name]}</svg>;
}

