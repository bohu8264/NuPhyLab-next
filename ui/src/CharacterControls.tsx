import {useLayoutEffect, type ReactNode} from 'react';
import {Check, Move, RotateCcw, X} from 'lucide-react';
import {useLanguage} from './i18n';
import {rangeStyle} from './rangeStyle';
import './character-choices.css';

export type Adjustment='move'|'cancel'|'sizeStart'|'reset';

type Controls={
  kind:'egg'|'buddy'; width:number; baseWidth:number; custom:boolean; moving:boolean; placed:boolean; disabled:boolean;
  onAction:(op:Adjustment)=>void; onResize:(width:number)=>void; children?:ReactNode;
};
export function CharacterControls({kind,width,baseWidth,custom,moving,placed,disabled,onAction,onResize,children}:Controls) {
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
  const percent=5*Math.round(width*20/baseWidth);
  const label=en?'Size':'显示大小';
  return <>
    <label className={'character-size '+kind+'-size'}>
      <span>{label}</span>
      <input type="range" min={50} max={200} step={5} value={percent} aria-label={label}
        aria-valuetext={percent+'%'} style={rangeStyle(percent,50,200)} disabled={disabled||moving}
        onPointerDown={e=>{if(e.isPrimary&&e.button===0)onAction('sizeStart')}}
        onChange={e=>onResize(Math.round(baseWidth*Number(e.target.value)/100))}/>
      <output>{percent}%</output>
    </label>
    <div className={'character-actions '+kind+'-actions'}>
      <button type="button" className={'character-position '+kind+'-position'} aria-pressed={adjusting}
        disabled={disabled} onClick={()=>onAction(adjusting?'cancel':'move')}>
        {placed?<Check/>:moving?<X/>:<Move/>}
        {placed?(en?'Done':'完成'):moving?(en?'Cancel':'取消'):(en?'Adjust position':'调整位置')}
      </button>
      {children}
      <button type="button" className={'character-reset '+kind+'-reset'}
        disabled={disabled||moving||(!custom&&width===baseWidth)} onClick={()=>onAction('reset')}>
        <RotateCcw/>{en?'Reset':'恢复默认'}
      </button>
    </div>
  </>;
}
