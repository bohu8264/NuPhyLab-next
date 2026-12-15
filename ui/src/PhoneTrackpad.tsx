import {useCallback,useEffect,useRef,useState} from 'react'
import {ArrowUpDown,RotateCw,GalleryHorizontalEnd,AppWindow,ZoomIn,Hand,MousePointer2,MousePointerClick,ScanLine,Smartphone,Wifi} from 'lucide-react'
import {Button} from './primitives'
import {useLanguage} from './i18n'
import './phone-trackpad.css'

type PadState={
  phase:'off'|'starting'|'scan'|'confirm'|'connected'|'reconnect'
  permission:boolean; networks:string[]; address:string; device:string; peer:string
  code:string; requestID:string; qr:string; seconds:number; reason:string
}
type Bridge={postMessage:(body:Record<string,string>)=>Promise<PadState>}
const padBridge=()=> (window as unknown as {webkit?:{messageHandlers?:{phoneTrackpad?:Bridge}}}).webkit?.messageHandlers?.phoneTrackpad

function DeviceArt({ready}:{ready:boolean}){
  return <svg aria-hidden viewBox="0 0 208 166" fill="none" stroke="currentColor" strokeLinecap="round" strokeLinejoin="round">
    <rect x="14" y="26" width="160" height="103" rx="10" fill="#fff" strokeWidth="2.3"/>
    <path strokeWidth="2.3" d="M78 129l-3 13h38l-3-13m-45 14h58"/>
    <path strokeWidth="1.8" strokeDasharray="1 5" stroke="#a4a4ad" d="M52 96c0-24 27-24 27-49 0 24 19 44 53 44"/>
    <path d="M79 62l7 35 7-10 13-3z" fill="#1d1d1f" stroke="white" strokeWidth="2"/>
    <rect x="137" y="56" width="55" height="99" rx="12" fill="white" stroke="#f5f5f7" strokeWidth="11"/>
    <rect x="137" y="56" width="55" height="99" rx="12" strokeWidth="2.5"/>
    <path strokeWidth="3.5" d="M159 63h11"/><path strokeWidth="2" d="M157 148h15"/>
    {ready?<path d="M156 104l6 6 12-13" strokeWidth="3"/>:<><circle cx="165" cy="105" r="14" fill="#f0f0f3" stroke="none"/><circle cx="165" cy="105" r="6.5" fill="#c4c4cb" stroke="none"/></>}
  </svg>
}

export function PhoneTrackpad(){
  const en=useLanguage()==='en', t=(zh:string,english:string)=>en?english:zh
  const [state,setState]=useState<PadState>(),[address,setAddress]=useState(''),[busy,setBusy]=useState(false),[error,setError]=useState(false)
  const serial=useRef(0), action=useRef(false)
  const send=useCallback(async(op='status',args:Record<string,string>={})=>{
    if(action.current)return
    const id=++serial.current
    if(op!=='status'){action.current=true;setBusy(true)}
    try{
      const bridge=padBridge()
      if(!bridge)throw Error('Unavailable')
      const updated=await bridge.postMessage({op,...args})
      if(id===serial.current){setState(updated);setError(false)}
    }catch{if(id===serial.current)setError(true)}
    finally{if(op!=='status'){action.current=false;setBusy(false)}}
  },[])
  useEffect(()=>{
    if(!padBridge()){setError(true);return}
    const refresh=()=>{if(!document.hidden)void send()}
    refresh()
    const timer=window.setInterval(refresh,850)
    document.addEventListener('visibilitychange',refresh)
    return ()=>{serial.current++;clearInterval(timer);document.removeEventListener('visibilitychange',refresh)}
  },[send])

  const phase=state?.phase??'off', confirm=phase==='confirm', scanning=phase==='scan', connected=phase==='connected'
  const networks=state?.networks??[], ip=networks.includes(address)?address:networks[0]
  const needsPermission=!!state&&!state.permission
  const title=error?t('触控板暂不可用','Trackpad unavailable'):
    needsPermission?t('允许控制指针','Allow pointer control'):
    !state||phase==='starting'?t('正在准备连接','Preparing to connect'):
    !networks.length?t('先连接 Wi-Fi','Connect to Wi-Fi'):
    scanning?t('用手机相机扫码','Scan with your phone'):
    confirm?t('配对码一致吗？','Do the codes match?'):
    connected?t('手机已连接','Phone connected'):
    phase==='reconnect'?t('正在重新连接','Reconnecting'):
    t('用手机控制这台 Mac','Control this Mac with your phone')
  const notes:Record<string,string>={
    network:t('连接失败，请检查局域网和防火墙设置后重试。','Check the local network and firewall, then try again.'),
    page:t('找不到触控板页面，请重新安装应用。','The phone page is missing. Reinstall NuPhy Lab.'),
    expired:t('配对已超时，请生成新二维码。','Pairing timed out. Generate a new code.'),
    locked:t('会话已暂停，请在解锁并退出密码输入后重新连接。','Unlock the Mac and leave password fields before reconnecting.'),
    idle:t('超过 10 分钟没有操作，已断开。','Disconnected after 10 minutes of inactivity.'),
    ended:t('连接已结束。','Session ended.'),denied:t('未允许这次连接。','Pairing declined.')
  }
  const how=error?t('请在 Mac 版 NuPhy Lab 中打开。若已连接，可在菜单栏停止。','Open in NuPhy Lab on Mac. You can also stop from the menu bar.'):
    needsPermission?t('在「系统设置 → 隐私与安全性 → 辅助功能」中允许 NuPhy Lab，然后回到这里。','Allow NuPhy Lab in System Settings → Privacy & Security → Accessibility, then come back.'):
    !state?'':!networks.length?t('手机和 Mac 需要接入同一可信局域网。','Join the same trusted local network on both devices.'):
    scanning?t('手机连上同一 Wi-Fi，扫码后用浏览器打开。','Use the same Wi-Fi and open the code in your browser.'):
    confirm?t('确认数字一致后，手机可控制指针、缩放和切换桌面。','Only allow matching codes. Your phone can control the pointer, zoom and switch desktops.'):
    connected?t('可以切换到其他应用。请保持手机页面打开，锁屏会断开。','Switch apps on your Mac. Keep the phone page open. Locking this Mac disconnects it.'):
    phase==='reconnect'?t('回到手机上的触控板页面，已松开拖动。','Return to the trackpad page on your phone. Dragging has stopped.'):
    t('手机与 Mac 接入同一可信 Wi-Fi。用相机扫码，在 Mac 上确认后即可操作。','Join the same trusted Wi-Fi, scan the code and approve the connection on this Mac.')
  return <section className="phone-pad">
    <div className="phone-pair">
      <div className="phone-pair-art">
        {scanning&&state?.qr?<img src={state.qr} alt={t('手机触控板配对二维码','Trackpad pairing QR code')} draggable={false}/>:
          confirm?<strong>{state?.code}</strong>:<DeviceArt ready={connected}/>}
      </div>
      <div className="phone-pair-info">
        <h2 aria-live="polite">{title}</h2>
        <p>{how}</p>
        {phase==='off'&&!error&&state&&!needsPermission&&networks.length>1&&<select aria-label={t('本机网络','Network')} value={ip} onChange={e=>setAddress(e.target.value)}>{networks.map(n=><option key={n}>{n}</option>)}</select>}
        {!error&&state?.reason&&notes[state.reason]&&<p role="status">{notes[state.reason]}</p>}
        {state&&phase!=='off'&&phase!=='starting'&&<div className="phone-network">
          {state.peer?<><Smartphone size={14}/>{state.device==='Browser'?t('手机浏览器','Browser'):state.device} · {state.peer}</>:<><Wifi size={14}/>{state.address}</>}
          {!connected&&<span>{state.seconds} s</span>}
        </div>}
        <div className="phone-pair-actions">
          {phase==='off'&&state&&!error&&(needsPermission?<Button disabled={busy} kind="primary" onClick={()=>void send('permission')}>{t('打开辅助功能','Open Accessibility')}</Button>:
            <Button disabled={busy||!ip} kind="primary" icon={<ScanLine size={16}/>} onClick={()=>void send('start',{address:ip})}>{t('生成二维码','Show QR code')}</Button>)}
          {confirm&&state&&!error&&<>
            <Button kind="primary" disabled={busy} onClick={()=>void send('accept',{requestID:state.requestID})}>{t('允许','Allow')}</Button>
            <Button disabled={busy} onClick={()=>void send('deny',{requestID:state.requestID})}>{t('拒绝','Decline')}</Button>
          </>}
          {phase!=='off'&&(!confirm||error)&&<Button kind={connected?'primary':'secondary'} disabled={busy} onClick={()=>void send('stop')}>{connected||phase==='reconnect'?t('断开连接','Disconnect'):t('取消','Cancel')}</Button>}
        </div>
      </div>
    </div>
    <h3>{t('触控手势','Gestures')}</h3>
    <div className="phone-gestures">
      {([
        [MousePointer2,t('移动与选择','Move and select'),t('单指滑动，轻点或连点两下。','Slide one finger. Tap or double-tap.')],
        [Hand,t('拖动','Drag'),t('长按后滑动，或按住左键再滑动。','Hold then slide, or slide while holding Left.')],
        [ArrowUpDown,t('滚动','Scroll'),t('拖住右侧滚轮，松手即停。速度在手机设置中调节。','Hold the wheel to scroll. Adjust its speed on your phone.')],
        [MousePointerClick,t('右键','Right-click'),t('双指轻点，或点「右键」。','Tap with two fingers or use the Right button.')],
        [ZoomIn,t('缩放','Zoom'),t('双指张开放大，捏合缩小。','Spread two fingers to zoom in, pinch to zoom out.')],
        [GalleryHorizontalEnd,t('切换桌面','Switch desktops'),t('三指左滑到下一桌面，右滑返回。','Swipe left with three fingers for the next space, right to go back.')],
        [RotateCw,t('横竖屏与全屏','Full screen'),t('旋转手机自动切换。点顶部全屏，双击滚轮退出。','Rotate freely. Tap Full Screen, then double-tap the wheel to exit.')],
        [AppWindow,t('查看窗口','Show windows'),t('三指上滑看所有窗口，下滑看当前应用。','Swipe up with three fingers for all windows, down for app windows.')]
      ] as const).map(([Icon,label,detail])=><div key={label}><Icon size={19} strokeWidth={1.65}/><div><strong>{label}</strong><p>{detail}</p></div></div>)}
    </div>
    <small>{t('缩放使用当前应用的 ⌘＋ / ⌘－，三指滑动使用系统的 ⌃ 方向键。可从 Mac 菜单栏断开。','Zoom uses ⌘+ / ⌘− in the active app. Three-finger gestures use Control + arrow keys. Disconnect from the menu bar.')}</small>
  </section>
}
