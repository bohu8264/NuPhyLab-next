import {useState} from 'react';
import {getKeyboardProfile,isKeyboardModel} from '../../shared/keyboard-models.mjs';
import {X} from 'lucide-react';
import {firmwarePrompt,showFirmwareGuide,useStartupCopy} from './StartupGuide';
import {Button,run} from './primitives';
import type {AppState,Command} from './types';
import './keyboard-connection-notice.css';

const options = [
  ['de','德国 · QWERTZ','German · QWERTZ'],
  ['fr','法国 · AZERTY','French · AZERTY'],
  ['uk','英国 · QWERTY','British · QWERTY'],
  ['iso','其他 · 通用 ISO','Other · Generic ISO'],
] as const;

export function KeycapPicker({state,command}:{state:AppState;command:Command}) {
  const copy=useStartupCopy(),device=state.device;
  const [saving,setSaving]=useState(false),[error,setError]=useState('');
  if (!device.connected || device.modelId!=='air75-v3-iso') return null;
  const save=async(region:string)=>{
    setSaving(true);setError('');
    try { await command({op:'setKeycapRegion',region,connectionSessionId:device.connectionSessionId},{silent:true}); }
    catch { setError(copy('键帽选择未保存，请检查连接后重试。','Could not save this layout. Check the connection and try again.')); }
    finally { setSaving(false); }
  };
  return <div className="keycap-picker">
    <label>{copy('键帽配列','Keycap layout')} <select value={device.keycaps?.region??''} disabled={saving} onChange={e=>void save(e.target.value)}>
      <option disabled value="">{copy('按实体键帽选择','Match the printed keycaps')}</option>
      {options.map(([id,zh,en])=><option key={id} value={id}>{copy(zh,en)}</option>)}
      {['saved','session'].includes(device.keycaps?.source??'')&&<option value="auto">{copy('恢复自动识别','Use USB detection')}</option>}
    </select></label>
    {device.keycaps?.source==='session'&&<small>{copy('键盘未提供独立序列号，此选择适用于本次连接。','This keyboard has no unique serial. This choice applies to this connection.')}</small>}
    {error&&<small role="alert">{error}</small>}
  </div>;
}

export function KeyboardConnectionNotice({state,command,openDevice,onDevice}:{state:AppState;command:Command;openDevice:()=>void;onDevice:boolean}) {
  const copy=useStartupCopy(),[dismissed,setDismissed]=useState(false);
  const {device,firmware}=state;
  if (dismissed || !firmware || firmware.modelId!==device.modelId) return null;
  const version=firmware.current??'—';
  let message=copy('正在核对官方固件…','Checking the official firmware…');
  if (firmware.checking) message=copy('正在检查键盘固件…','Checking keyboard firmware…');
  else if (firmware.latestConfirmed && firmware.status==='newer') message=copy(`已装固件 ${version}，高于官方列出的 ${firmware.latest}。`,`Installed firmware ${version} is newer than the listed ${firmware.latest}.`);
  else if (firmware.latestConfirmed && firmware.status==='current') message=copy(`固件 ${version} 已是官方最新版。`,`Firmware ${version} is up to date.`);
  else if (firmware.latestConfirmed && firmware.updateAvailable && firmware.latestSupported===false) message=copy(`已装 ${version}，官方已列出 ${firmware.latest}。新版灯光兼容性待验证。`,`Installed ${version}. NuPhy lists ${firmware.latest}. Lighting compatibility with that release is awaiting verification.`);
  else if (firmware.latestConfirmed && firmware.updateAvailable) message=copy(`已装 ${version}，官方新版 ${firmware.latest} 可供更新。`,`Installed ${version}. Official update ${firmware.latest} is available.`);
  else if (firmware.updateRequired) message=copy(`已装 ${version}，请在 NuPhyIO 更新此配列的固件。`,`Update firmware ${version} for this layout in NuPhyIO.`);
  else if (firmware.error || firmware.stale || ['unavailable','unknown'].includes(firmware.status)) message=copy(`已装固件 ${version}，暂时无法确认官方最新版。`,`Installed firmware ${version}. The latest official version is unconfirmed.`);
  const unknown=device.modelId==='air75-v3-iso' && !device.keycaps?.region;
  // Keep the version in Device. A successful check needs no banner on every page.
  const verified=firmware.latestConfirmed && (firmware.status==='current' || firmware.status==='newer');
  if (!unknown && verified && !firmware.updateRequired && !firmware.updateAvailable
      && !firmware.error && !firmware.stale && !firmwarePrompt(state)) return null;
  return <div className="keyboard-connection-notice">
    <div className="keyboard-connection-line"><span role="status"><strong>{isKeyboardModel(device.modelId)?getKeyboardProfile(device.modelId).name:device.model}</strong> · {message}</span>
      {firmwarePrompt(state)&&<Button kind="ghost" disabled={firmware.checking} onClick={showFirmwareGuide}>{copy('查看固件更新','Review firmware update')}</Button>}
      {!onDevice&&<Button kind="ghost" onClick={openDevice}>{copy('设备详情','Device details')}</Button>}
      {firmware.error&&!firmware.checking&&<Button kind="ghost" onClick={()=>run(command({op:'checkFirmware'}))}>{copy('重新检查固件','Check firmware again')}</Button>}
      <button type="button" className="dismiss-connection" aria-label={copy('关闭连接提示','Dismiss connection notice')} onClick={()=>setDismissed(true)}><X size={14}/></button>
    </div>
    {unknown&&!onDevice&&<div className="keyboard-keycap-question"><span>{copy('已识别欧配。请选择和键帽一致的版本。','ISO detected. Select the version printed on your keycaps.')}</span><KeycapPicker state={state} command={command}/></div>}
  </div>;
}
