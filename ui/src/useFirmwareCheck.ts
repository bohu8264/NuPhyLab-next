import {useEffect,useRef,useState} from 'react';
import type {AppState,Command} from './types';

type Attempt={target:string; previous:number|null; phase:'sending'|'sent'|'failed'};

// The command only starts the request. Its result can still contain the last
// successful lookup. The regular state poll supplies the actual completion.
export function useFirmwareCheck(state:AppState|null, command:Command) {
  const device=state?.device,fw=state?.firmware;
  const detected=!!(device?.connected || device?.identified && device.firmwareDetectionAvailable);
  const target=detected ? JSON.stringify([device?.modelId,device?.connectionSessionId,device?.firmware]) : '';
  const [attempt,setAttempt]=useState<Attempt>();
  const inFlight=useRef(false);
  useEffect(()=>{setAttempt(undefined);inFlight.current=false;},[target]);
  const active=attempt?.target===target?attempt:undefined;
  const busy=detected && (active?.phase==='sending'||fw?.checking===true);
  const matches=detected && fw?.modelId===device?.modelId && fw?.current===device?.firmware;
  const fresh=matches && fw?.latestConfirmed && !fw.stale && !fw.error;
  const completed=!!(active?.phase==='sent' && !busy && fresh && fw?.checkedAt!=null &&
    fw.checkedAt!==active.previous && ['updateAvailable','current','newer'].includes(fw.status));
  const failed=!!(!busy && detected && (active?.phase==='failed' ||
    (active?.phase==='sent' && !completed) || (matches && (fw?.error||fw?.stale||fw?.status==='unavailable'))));
  // Repeat checks should have visible feedback even when the versions are identical.
  useEffect(()=>{
    if(!completed)return;
    const timer=window.setTimeout(()=>setAttempt(undefined),4000);
    return ()=>window.clearTimeout(timer);
  },[completed,attempt]);
  const check=async()=>{
    if(!target||busy||inFlight.current)return;
    inFlight.current=true;
    const request:Attempt={target,previous:fw?.checkedAt??null,phase:'sending'};
    setAttempt(request);
    try {
      await command({op:'checkFirmware'},{silent:true});
      setAttempt(current=>current===request?{...request,phase:'sent'}:current);
    } catch {
      setAttempt(current=>current===request?{...request,phase:'failed'}:current);
    } finally {inFlight.current=false;}
  };
  return {detected,busy,completed,failed,fresh,check};
}
