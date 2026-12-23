import {useLayoutEffect, type ReactNode} from 'react';
import {Check, Maximize, Minimize, Move, RotateCcw, X} from 'lucide-react';
import {useLanguage} from './i18n';
import {rangeStyle} from './rangeStyle';
import './character-choices.css';

export type Adjustment='move'|'cancel'|'sizeStart'|'reset';

type Controls={
  kind:'egg'|'buddy'; width:number; baseWidth:number; custom:boolean; moving:boolean; placed:boolean; disabled:boolean;
  onAction:(op:Adjustment)=>void; onResize:(width:number)=>void; children?:ReactNode;
  screen?:{active:boolean; maxPercent:number; toggle:(active:boolean)=>void};
};
export function CharacterControls({kind,width,baseWidth,custom,moving,placed,disabled,onAction,onResize,children,screen}:Controls) {
  const en=useLanguage()==='en';
  const adjusting=moving||placed;
  useLayoutEffect(()=>{
    if(!adjusting)return;
    const cancel=(event:KeyboardEvent)=>{
      if(event.key==='Escape'){event.preventDefault();onAction('cancel')}
    };
    window.addEventListener('keydown',cancel,true);
    return ()=>window.removeEventListener('keydown',cancel,true);
  },[adjusting,onAction]);
  const max=screen?.maxPercent??200;
  const step=screen?1:5;
  const percent=screen?.active ? max : Math.min(max-(screen?1:0),step*Math.round(width*100/(baseWidth*step)));
  const label=en?'Size':'显示大小';
  const full=en?'Full screen':'全屏';
  const restore=en?'Restore previous size':'还原上次大小';
  return <>
    <div className={'character-size '+kind+'-size'}>
      <span>{label}</span>
      <input type="range" min={50} max={max} step={step} value={percent} aria-label={label}
        aria-valuetext={screen?.active?full:percent+'%'} style={rangeStyle(percent,50,max)} disabled={disabled||moving}
        onPointerDown={e=>{if(e.isPrimary&&e.button===0)onAction('sizeStart')}}
        onChange={e=>{
          const value=Number(e.target.value);
          if(screen&&value===max)screen.toggle(true);
          else onResize(Math.round(baseWidth*value/100));
        }}/>
      <output>{percent}%</output>
      {screen&&<button type="button" className="egg-fullscreen" aria-pressed={screen.active}
        disabled={disabled||moving} aria-label={screen.active?restore:full} title={screen.active?restore:full}
        onClick={()=>screen.toggle(!screen.active)}>
        {screen.active?<Minimize/>:<Maximize/>}{full}
      </button>}
    </div>
    <div className={'character-actions '+kind+'-actions'}>
      <button type="button" className={'character-position '+kind+'-position'} aria-pressed={adjusting}
        disabled={disabled||!!screen?.active} onClick={()=>onAction(adjusting?'cancel':'move')}>
        {placed?<Check/>:moving?<X/>:<Move/>}
        {placed?(en?'Done':'完成'):moving?(en?'Cancel':'取消'):(en?'Adjust position':'调整位置')}
      </button>
      {children}
      <button type="button" className={'character-reset '+kind+'-reset'}
        disabled={disabled||moving||(!custom&&width===baseWidth&&!screen?.active)} onClick={()=>onAction('reset')}>
        <RotateCcw/>{en?'Reset':'恢复默认'}
      </button>
    </div>
  </>;
}
