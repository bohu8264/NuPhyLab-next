import { useEffect, useRef, useState, useSyncExternalStore, type ReactNode } from "react";
import { AudioLines, Blend, Brush, Hand, Keyboard, Sparkles, Zap } from "lucide-react";
import { GlassLayer, type GlassOptics } from "./third-party/liquid-glass/glass-layer";

// These are decorative layers only. Native buttons keep ownership of focus,
// shortcuts, activation and disabled state, even if the GPU process is lost.
const simplify = typeof window !== "undefined" && window.matchMedia?.(
  "(prefers-reduced-transparency: reduce), (prefers-contrast: more), (forced-colors: active), (prefers-reduced-motion: reduce)"
);
function subscribe(fn: () => void) {
  if (!simplify) return () => {};
  simplify.addEventListener("change",fn);
  return () => simplify.removeEventListener("change",fn);
}
const prefersSolid = () => !simplify || simplify.matches;
const solid = () => true;
const clear: GlassOptics = {
  tintColor:"#ffffff", borderColor:"#ffffff", borderWidth:1, borderAlpha:.72,
  outlineColor:"#1d1d1f", outlineWidth:.5, outlineAlpha:.12,
  light:.32, refraction:.65, rimShine:.5, rim:.42, inner:.3, shadow:.48
};
const ink: GlassOptics = {light:.36, rimShine:.85, rim:.85, bevel:.95, shadow:.5};

export function LabLens({scope}:{scope?:string}) {
  const simple=useSyncExternalStore(subscribe,prefersSolid,solid);
  if (simple) return null;
  return <GlassLayer material="clear" pull={false}
    tint={.83} blur={1.8} backdrop={scope} optics={clear}/>;
}

// The final circular control and the label share ONE hit area. A short click
// gets the same visible merge as a long press; neither delays the action.
export function ActionLens({icon,children,busy}:{icon:ReactNode;children:ReactNode;busy?:boolean}) {
  const simple=useSyncExternalStore(subscribe,prefersSolid,solid);
  const [pressed,setPressed]=useState(false);
  const mark=useRef<HTMLSpanElement>(null);
  useEffect(()=>{
    const host=mark.current?.parentElement;
    if (simple) { setPressed(false); return; }
    if (!host) return;
    let timer=0, held=false;
    const merge=()=>{held=true;window.clearTimeout(timer);setPressed(true)};
    const release=()=>{
      if (!held) return;
      held=false;
      timer=window.setTimeout(()=>setPressed(false),285);
    };
    const key=(e:KeyboardEvent)=>{if(!e.repeat && (e.key==="Enter"||e.key===" ")) merge()};
    const down=(e:PointerEvent)=>{if(e.button===0 && !host.matches(':disabled'))merge()};
    host.addEventListener("pointerdown",down);
    host.addEventListener("keydown",key);
    host.addEventListener("keyup",release);
    host.addEventListener("blur",release);
    window.addEventListener("pointerup",release,true);
    window.addEventListener("pointercancel",release,true);
    window.addEventListener("blur",release);
    return ()=>{
      window.clearTimeout(timer);
      host.removeEventListener("pointerdown",down);
      host.removeEventListener("keydown",key);
      host.removeEventListener("keyup",release);
      host.removeEventListener("blur",release);
      window.removeEventListener("pointerup",release,true);
      window.removeEventListener("pointercancel",release,true);
      window.removeEventListener("blur",release);
    };
  },[simple]);
  const merged=pressed||busy;
  return <>
    {!simple&&<GlassLayer material="tinted" droplet={merged?"merged":"apart"} optics={ink} pull={false}/>}
    <span className="lab-action-label" ref={mark}>{children}</span>
    <span aria-hidden="true" className="lab-action-orb" data-glass-drop="" data-joined={!!merged}>{icon}</span>
  </>;
}
const symbols = {stock:Keyboard,paint:Brush,animation:Blend,trigger:Zap,audio:AudioLines,"ai-lighting":Sparkles,"air-paint":Hand};
export function ModeSymbol({mode}:{mode:keyof typeof symbols}) {
  const Icon=symbols[mode];
  return <Icon size={16} strokeWidth={1.8} aria-hidden="true"/>;
}
