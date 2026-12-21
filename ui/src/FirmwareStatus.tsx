import {Check,CircleAlert} from 'lucide-react';
import {Button} from './primitives';
import {firmwarePrompt,showFirmwareGuide,useStartupCopy} from './StartupGuide';
import type {AppState,Command} from './types';

export function FirmwareStatus({state}:{state:AppState|null;command:Command}){
  const copy=useStartupCopy(),fw=state?.firmware,outdated=firmwarePrompt(state);
  if(!fw?.current||!state?.device.connected&&!state?.device.identified)return null;
  const current=fw.latestConfirmed&&fw.status==='current'&&!outdated;
  return <section className={`firmware-status ${outdated?'has-update':''}`} aria-label={copy('键盘固件','Keyboard firmware')}>
    <div className="firmware-copy">
      <h3>{outdated?<CircleAlert size={16}/>:<Check size={16}/>} {outdated?(outdated.required?copy('请更新键盘固件','Update keyboard firmware'):copy('键盘固件有可用更新','Keyboard firmware update available')):fw.latestConfirmed&&fw.status==='newer'?copy('已装版本高于官方列出的版本','Installed firmware is newer than the official listing'):current?copy('固件已是最新版','Firmware is up to date'):copy('键盘固件','Keyboard firmware')}</h3>
      <p>{outdated?copy('如需更新，请在 NuPhyIO 中确认适用的固件版本。','To update, check the matching firmware version in NuPhyIO.'):`${copy('当前','Current')} ${fw.current}`}</p>
    </div>
    {outdated&&<Button kind="primary" onClick={showFirmwareGuide}>{copy('前往 NuPhyIO 更新','Update in NuPhyIO')}</Button>}
  </section>;
}
