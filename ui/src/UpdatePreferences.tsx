import {useState} from 'react';
import {Button,run} from './primitives';
import {nativeCodexKeys} from './codexKeys';
import {OfficialDriverAccess,useStartupCopy} from './StartupGuide';
import {useFirmwareCheck} from './useFirmwareCheck';
import {availableFirmwareUpdate} from '../../shared/firmware-onboarding.mjs';
import type {AppState,Command} from './types';
import packageInfo from '../../package.json';
import './update-notices.css';

export function UpdatePreferences({state,command}:{state:AppState|null;command:Command}){
  const copy=useStartupCopy();
  const [checking,setChecking]=useState(false),[error,setError]=useState('');
  const update=availableFirmwareUpdate(state),fw=state?.firmware;
  const check=useFirmwareCheck(state,command);
  const needsLab=state?.device.connection?.status==='updateRequired'||state?.device.errorCode==='UNSUPPORTED_FIRMWARE';
  const checkApp=async()=>{
    if(checking)return;setChecking(true);setError('');
    try{if(!await nativeCodexKeys({kind:'checkForUpdates'}))setError(copy('请在 NuPhy Lab 桌面应用中检查软件更新。','Check for software updates in the NuPhy Lab desktop app.'));}
    catch{setError(copy('暂时无法检查软件更新，请稍后重试。','Could not check for software updates. Try again shortly.'));}
    finally{setChecking(false);}
  };
  const firmwareStatus=!check.detected?copy('通过 USB 连接键盘后可检查固件。','Connect your keyboard by USB to check its firmware.')
    :check.busy?copy('正在检查键盘固件…','Checking keyboard firmware…')
    :check.failed?copy('未能确认最新固件，请检查网络后重试。','Could not confirm the latest firmware. Check your connection and try again.')
    :update?copy(`当前 ${update.current}，官方版本 ${update.target}。`,`Installed ${update.current} · Official release ${update.target}`)
    :check.fresh&&fw?.status==='current'?copy(`${fw.current} 已是最新版本。`,`Firmware ${fw.current} is up to date.`)
    :check.fresh&&fw?.status==='newer'?copy(`${fw.current} 高于官方列出的 ${fw.latest}。`,`Installed ${fw.current} is newer than the listed ${fw.latest}.`)
    :copy('尚未确认最新固件，请重新检查。','The latest firmware is unconfirmed. Check again.');
  return <div className="lab-update-preferences">
    <section className="lab-setting-panel lab-update-panel" aria-label={copy('软件更新','Software updates')}>
      <div className="lab-setting-row lab-app-update-row"><div className="lab-app-update-brand"><img src="/nuphy-studio.png" alt="" width={48} height={48}/><div><h2>NuPhy Lab</h2><p>{copy('当前版本','Installed version')} {state?.build?.version||packageInfo.version}</p></div></div><Button busy={checking} onClick={()=>run(checkApp())}>{copy('检查软件更新','Check app updates')}</Button></div>
      {needsLab&&<p role="status">{copy('要使用这把键盘的灯光功能，请先更新 NuPhy Lab 软件。','Update the NuPhy Lab app to use lighting on this keyboard.')}</p>}
      {error&&<p className="settings-v6-note is-error" role="alert">{error}</p>}
      <details className="update-reminders">
        <summary>{copy('更新提醒规则','Update reminders')}</summary>
        <p>{copy('选「稍后」会暂停提醒 24 小时。选「跳过此版本」后，下个版本再提醒。你可以随时手动检查更新。','Later pauses reminders for 24 hours. Skip This Version waits for a newer release. You can check manually at any time.')}</p>
      </details>
    </section>
    <section className="lab-setting-panel lab-update-panel" aria-label={copy('键盘固件','Keyboard firmware')}>
      <div className="lab-setting-row lab-firmware-row">
        <div>
          <h3>{copy('键盘固件','Keyboard firmware')}{update&&!check.failed&&!check.busy&&<span className="lab-firmware-update-label">{update.latestUnverified?copy('待验证','Unverified'):copy('有可用更新','Update available')}</span>}</h3>
          <p role="status" aria-atomic="true">{check.completed&&<strong>{copy('检查完成 · ','Check complete · ')}</strong>}{firmwareStatus}</p>
        </div>
        <Button disabled={!check.detected||check.busy} busy={check.busy} onClick={()=>run(check.check())}>
          {check.failed?copy('重新检查','Try again'):copy('检查固件','Check firmware')}
        </Button>
      </div>
      {update&&!check.failed&&<div className="lab-firmware-next">
        {update.latestUnverified
          ? <p>{copy('此固件尚未通过兼容验证。请保留当前固件，先检查上方的 NuPhy Lab 软件更新。','Compatibility is unverified. Keep your current firmware and check for NuPhy Lab app updates above.')}</p>
          : <>
            <div>
              <p>{copy('在 NuPhyIO 中更新键盘固件，完成后关闭网页并返回。','Update the keyboard firmware in NuPhyIO, then close the page and return here.')}</p>
              {update.pairedReceiverUpdate&&<p>{copy('使用 2.4G 时，请同时更新键盘和接收器。','For 2.4G, update both the keyboard and receiver.')}</p>}
            </div>
            <OfficialDriverAccess compact disabled={check.busy} label={copy('前往 NuPhyIO 更新固件','Update firmware in NuPhyIO')}/>
          </>}
      </div>}
    </section>
  </div>;
}
