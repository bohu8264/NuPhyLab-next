import AppKit
import ApplicationServices
import Carbon
import CoreAudio
import AudioToolbox

enum DeckAudio {
    static let system = AudioObjectID(kAudioObjectSystemObject)
    static func address(_ selector:AudioObjectPropertySelector, _ scope:AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector:selector,mScope:scope,mElement:kAudioObjectPropertyElementMain)
    }
    static func read<T>(_ id:AudioObjectID,_ a:AudioObjectPropertyAddress,_ initial:T) -> T? {
        var address=a, value=initial, bytes=UInt32(MemoryLayout<T>.size)
        guard AudioObjectHasProperty(id,&address) else { return nil }
        return withUnsafeMutablePointer(to:&value) { ptr in
            AudioObjectGetPropertyData(id,&address,0,nil,&bytes,ptr)==noErr ? ptr.pointee : nil
        }
    }
    static func write<T>(_ id:AudioObjectID,_ a:AudioObjectPropertyAddress,_ value:T) throws {
        var address=a, value=value, settable:DarwinBoolean=false
        guard AudioObjectIsPropertySettable(id,&address,&settable)==noErr, settable.boolValue,
              withUnsafePointer(to:&value,{ AudioObjectSetPropertyData(id,&address,0,nil,UInt32(MemoryLayout<T>.size),$0) })==noErr else { throw DeckFault.unavailable }
    }
    static func device(_ input:Bool) -> AudioObjectID? {
        read(system,address(input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice),UInt32(0)).flatMap { $0 == 0 ? nil : $0 }
    }
    static func volume(_ input:Bool) -> (AudioObjectID, AudioObjectPropertyAddress, Float32)? {
        guard let device=device(input) else { return nil }
        let scope=input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput
        for selector in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume,kAudioDevicePropertyVolumeScalar] {
            let a=address(selector,scope)
            if let value=read(device,a,Float32(0)) { return (device,a,value) }
        }
        return nil
    }
    static func mute(_ input:Bool) -> (AudioObjectID, AudioObjectPropertyAddress, UInt32)? {
        guard let id=device(input) else { return nil }
        let a=address(kAudioDevicePropertyMute,input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput)
        return read(id,a,UInt32(0)).map { (id,a,$0) }
    }
    static func isMuted(_ input:Bool) -> Bool? {
        if let (_,_,v)=mute(input) { return v != 0 }
        return volume(input).map { $0.2 == 0 }
    }
    static func string(_ id:AudioObjectID,_ property:AudioObjectPropertySelector) -> String? {
        var a=address(property), raw:Unmanaged<CFString>?, bytes=UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id,&a,0,nil,&bytes,&raw)==noErr else { return nil }
        return raw?.takeRetainedValue() as String?
    }
    struct Device { let id:AudioObjectID, uid:String, name:String }
    static func devices(_ input:Bool) -> [Device] {
        var a=address(kAudioHardwarePropertyDevices), bytes:UInt32=0
        guard AudioObjectGetPropertyDataSize(system,&a,0,nil,&bytes)==noErr,bytes>0 else { return [] }
        var ids=[AudioObjectID](repeating:0,count:Int(bytes)/MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system,&a,0,nil,&bytes,&ids)==noErr else { return [] }
        return ids.compactMap { id in
            var stream=address(kAudioDevicePropertyStreams,input ? kAudioDevicePropertyScopeInput:kAudioDevicePropertyScopeOutput), size:UInt32=0
            guard AudioObjectGetPropertyDataSize(id,&stream,0,nil,&size)==noErr,size>0,
                  let uid=string(id,kAudioDevicePropertyDeviceUID), let name=string(id,kAudioObjectPropertyName) else { return nil }
            return Device(id:id,uid:uid,name:name)
        }
    }
    static func setOutputVolume(_ value:Double) throws {
        guard value.isFinite,(0...1).contains(value),let (device,address,_)=volume(false) else { throw DeckFault.unavailable }
        try write(device,address,Float32(value))
    }
    static func apply(_ action:String,_ argument:String,defaults:UserDefaults) throws {
        if ["inputDevice","outputDevice"].contains(action) {
            let input=action=="inputDevice"
            guard let d=devices(input).first(where: { $0.uid==argument }) else { throw DeckFault.unavailable }
            try write(system,address(input ? kAudioHardwarePropertyDefaultInputDevice:kAudioHardwarePropertyDefaultOutputDevice),d.id)
        } else if action=="volumeUp" || action=="volumeDown" {
            guard let (d,a,v)=volume(false) else { throw DeckFault.unavailable }
            try write(d,a,min(1,max(0,v+(action=="volumeUp" ? 0.0625 : -0.0625))))
        } else {
            let input=action=="mic"
            if let (d,a,v)=mute(input) { try write(d,a,UInt32(v==0 ? 1:0)); return }
            guard let (d,a,v)=volume(input), let uid=string(d,kAudioDevicePropertyDeviceUID) else { throw DeckFault.unavailable }
            let key="NuPhyLab.controlDeck.audio.\(input).\(uid)"
            if v>0 { try write(d,a,Float32(0)); defaults.set(Double(v),forKey:key) }
            else { try write(d,a,Float32(defaults.object(forKey:key) as? Double ?? 0.5)) }
        }
    }
}

@MainActor final class DeckSystem {
    var defaults: UserDefaults = .standard
    static let screenshotID = "com.apple.screencaptureui"
    static let codexID = "com.openai.codex"
    // Only fixed scripts may run. User-supplied arguments are never AppleScript source.
    static func script(_ code:String) async throws -> String {
        try await Task.detached(priority:.userInitiated) {
            let process=Process(), out=Pipe()
            process.executableURL=URL(fileURLWithPath:"/usr/bin/osascript")
            process.arguments=["-e",code]; process.standardOutput=out; process.standardError=FileHandle.nullDevice
            try process.run()
            let expires=Date().addingTimeInterval(10)
            while process.isRunning && Date()<expires {
                if Task.isCancelled { process.terminate(); throw CancellationError() }
                try await Task.sleep(nanoseconds:50_000_000)
            }
            if process.isRunning { process.terminate(); throw DeckFault("系统操作等待超时。","System action timed out.") }
            guard process.terminationStatus==0 else { throw DeckFault("应用未响应或未授予自动化权限。","The app did not respond or Automation access is missing.") }
            let data=out.fileHandleForReading.readDataToEndOfFile()
            return String(decoding:data.prefix(4096),as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
        }.value
    }
    func mediaInfo(ask:Bool) async throws -> String {
        try await currentTrack(ask:ask).description
    }
    func sendKey(_ key:DeckBinding,to pid:pid_t?=nil) throws {
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(), key.mouse==nil,
              !VoiceHotkeyPolicy.modifierCodes.contains(key.code), let source=CGEventSource(stateID:.combinedSessionState),
              let down=CGEvent(keyboardEventSource:source,virtualKey:CGKeyCode(key.code),keyDown:true),
              let up=CGEvent(keyboardEventSource:source,virtualKey:CGKeyCode(key.code),keyDown:false) else {
            throw DeckFault("请先允许辅助功能，并离开密码输入框。","Allow Accessibility and leave secure text fields first.")
        }
        for event in [down,up] {
            event.flags=CGEventFlags(rawValue:key.mods)
            event.setIntegerValueField(.eventSourceUserData,value:VoiceHotkeyPolicy.ownEventMarker)
            if let pid { event.postToPid(pid) } else { event.post(tap:.cghidEventTap) }
        }
    }
    func mediaKey(_ code:Int) throws {
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled() else { throw DeckFault("请先允许辅助功能。","Allow Accessibility first.") }
        for flag in [0xA,0xB] {
            guard let event=NSEvent.otherEvent(with:.systemDefined,location:.zero,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                           windowNumber:0,context:nil,subtype:8,data1:(code<<16)|(flag<<8),data2:-1)?.cgEvent else { throw DeckFault.unavailable }
            event.setIntegerValueField(.eventSourceUserData,value:VoiceHotkeyPolicy.ownEventMarker)
            event.post(tap:.cghidEventTap)
        }
    }
    func window(_ action:String,_ app:NSRunningApplication) throws {
        guard AXIsProcessTrusted() else { throw DeckFault("窗口操作需要辅助功能权限。","Window controls require Accessibility.") }
        let application=AXUIElementCreateApplication(app.processIdentifier)
        var raw:CFTypeRef?
        guard AXUIElementCopyAttributeValue(application,kAXFocusedWindowAttribute as CFString,&raw) == .success,
              let raw,CFGetTypeID(raw)==AXUIElementGetTypeID() else { throw DeckFault.unavailable }
        let window=raw as! AXUIElement
        if action=="minimize" {
            guard AXUIElementSetAttributeValue(window,kAXMinimizedAttribute as CFString,kCFBooleanTrue) == .success else { throw DeckFault.unavailable }; return
        }
        var p=CGPoint.zero, s=CGSize.zero
        func get(_ attr:String,_ type:AXValueType,_ ptr:UnsafeMutableRawPointer)->Bool {
            var v:CFTypeRef?
            guard AXUIElementCopyAttributeValue(window,attr as CFString,&v) == .success, let v,CFGetTypeID(v)==AXValueGetTypeID() else { return false }
            return AXValueGetValue(v as! AXValue,type,ptr)
        }
        guard get(kAXPositionAttribute,.cgPoint,&p),get(kAXSizeAttribute,.cgSize,&s),
              let first=NSScreen.screens.first else { throw DeckFault.unavailable }
        let frame=CGRect(origin:p,size:s)
        let screens=NSScreen.screens.map { screen -> CGRect in
            let f=screen.visibleFrame
            return CGRect(x:f.minX,y:first.frame.maxY-f.maxY,width:f.width,height:f.height)
        }
        func area(_ rect:CGRect)->CGFloat { rect.isNull ? 0 : rect.width*rect.height }
        let index=screens.indices.max { area(screens[$0].intersection(frame)) < area(screens[$1].intersection(frame)) } ?? 0
        var f=screens[index]
        let memory="NuPhyLab.controlDeck.window."+(app.bundleIdentifier ?? "")
        switch action {
        case "saveWindow": defaults.set([p.x,p.y,s.width,s.height].map(Double.init),forKey:memory); return
        case "restoreWindow":
            guard let n=defaults.array(forKey:memory) as? [Double],n.count==4 else { throw DeckFault("先记住这个应用的窗口位置。","Remember this app’s window layout first.") }
            f=CGRect(x:n[0],y:n[1],width:n[2],height:n[3])
            if !screens.contains(where: { area($0.intersection(f))>1024 }) { f.origin=screens[index].origin }
        case "nextDisplay":
            guard screens.count>1 else { throw DeckFault("当前只有一个显示器。","Only one display is available.") }
            f=screens[(index+1)%screens.count]; f.size=CGSize(width:min(s.width,f.width),height:min(s.height,f.height))
        case "center": f=CGRect(x:f.midX-s.width/2,y:f.midY-s.height/2,width:s.width,height:s.height)
        case "left","right": f.size.width=f.width/2; if action=="right" { f.origin.x += f.width }
        case "top","bottom": f.size.height=f.height/2; if action=="bottom" { f.origin.y += f.height }
        case "maximize": break
        default: throw DeckFault.invalid
        }
        var newP=f.origin, newS=f.size
        guard let pos=AXValueCreate(.cgPoint,&newP), let size=AXValueCreate(.cgSize,&newS) else { throw DeckFault.unavailable }
        if action != "center", AXUIElementSetAttributeValue(window,kAXSizeAttribute as CFString,size) != .success { throw DeckFault.unavailable }
        guard AXUIElementSetAttributeValue(window,kAXPositionAttribute as CFString,pos) == .success else {
            if action != "center",let original=AXValueCreate(.cgSize,&s) { _=AXUIElementSetAttributeValue(window,kAXSizeAttribute as CFString,original) }
            throw DeckFault.unavailable
        }
    }
    func installedURL(_ id:String)->URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier:id) ??
        NSRunningApplication.runningApplications(withBundleIdentifier:id).first(where:{!$0.isTerminated})?.bundleURL
    }
    func openApp(_ id:String) async throws {
        guard let url=installedURL(id) else { throw DeckFault("未安装指定应用。","The selected app is not installed.") }
        _ = try await NSWorkspace.shared.openApplication(at:url,configuration:NSWorkspace.OpenConfiguration())
    }
    func systemShortcut(_ id:String,_ fallback:DeckBinding? = nil) throws {
        let table=CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString,"com.apple.symbolichotkeys" as CFString) as? [String:[String:Any]]
        if let entry=table?[id] {
            guard entry["enabled"] as? Bool == true, let props=entry["value"] as? [String:Any], let p=props["parameters"] as? [Int], p.count>=3, (0...127).contains(p[1]) else {
                throw DeckFault("请在系统设置的键盘快捷键中启用此操作。","Enable this action in System Settings → Keyboard Shortcuts.")
            }
            try sendKey(DeckBinding(code:UInt32(p[1]),mods:UInt64(truncatingIfNeeded:p[2]),mouse:nil))
        } else if let fallback { try sendKey(fallback) }
        else { throw DeckFault.unavailable }
    }
    func run(_ action:String,_ arg:String,target:NSRunningApplication?) async throws -> String? {
        switch action {
        case "volumeUp","volumeDown","mic","outputMute","inputDevice","outputDevice": try DeckAudio.apply(action,arg,defaults:defaults)
        case "app","codex","settings","screenshot":
            try await openApp(["codex":Self.codexID,"settings":"com.apple.systempreferences","screenshot":Self.screenshotID][action] ?? arg)
        case "file","web":
            let url=action=="file" && DeckCatalog.validFile(arg) ? URL(fileURLWithPath:arg) : (action=="web" && DeckCatalog.validWeb(arg) ? URL(string:arg):nil)
            guard let url,NSWorkspace.shared.open(url) else { throw DeckFault.unavailable }
        case "brightnessUp","brightnessDown","play","next","previous":
            let codes=["brightnessUp":2,"brightnessDown":3,"play":16,"next":17,"previous":18]
            try mediaKey(codes[action]!)
        case "musicInfo": return try await mediaInfo(ask:true)
        case "rewind","fastForward":
            let p=try await currentTrack(ask:true).player
            let interval=action=="rewind" ? "- 10":"+ 10"
            _=try await Self.script("tell application \"\(p)\"\nset n to player position \(interval)\nif n < 0 then set n to 0\nset player position to n\nend tell")
        case "dark": _=try await Self.script("tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode")
        case "lock": try sendKey(.init(code:12,mods:(1<<18)|(1<<20)))
        case "desktop": try systemShortcut("36",.init(code:103,mods:1<<23))
        case "nextSpace","previousSpace": try systemShortcut(action=="nextSpace" ? "81":"79",.init(code:action=="nextSpace" ? 124:123,mods:1<<18))
        case "inputSource":
            let properties=[kTISPropertyInputSourceCategory as String:kTISCategoryKeyboardInputSource as String,
                            kTISPropertyInputSourceIsSelectCapable as String:true] as [String:Any]
            guard let list=TISCreateInputSourceList(properties as CFDictionary,false)?.takeRetainedValue() as? [TISInputSource],
                  list.count>1,let current=TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
                  let i=list.firstIndex(where:{CFEqual($0,current)}), TISSelectInputSource(list[(i+1)%list.count])==noErr else { throw DeckFault.unavailable }
        case "shortcut","focus":
            guard var parts=URLComponents(string:"shortcuts://run-shortcut"), !arg.isEmpty else { throw DeckFault.invalid }
            parts.queryItems=[URLQueryItem(name:"name",value:arg)]
            guard let url=parts.url,NSWorkspace.shared.open(url) else { throw DeckFault.unavailable }
        case "appKey":
            let parts=arg.components(separatedBy:"|")
            guard parts.count==2,let app=target,app.bundleIdentifier==parts[0],!app.isTerminated,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier==app.processIdentifier,
                  let key=DeckBinding.parse(parts[1]) else { throw DeckFault("请先切到对应应用。","Switch to the specified app first.") }
            try sendKey(key,to:app.processIdentifier)
        case "nextWindow":
            guard let app=target, app.isActive else { throw DeckFault.unavailable }
            try sendKey(.init(code:50,mods:1<<20),to:app.processIdentifier)
        default:
            guard let app=target,!app.isTerminated else { throw DeckFault.unavailable }
            try window(action,app)
        }
        return nil
    }
}
