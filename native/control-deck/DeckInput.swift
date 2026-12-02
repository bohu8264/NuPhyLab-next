import AppKit
import ApplicationServices
import Carbon

/// A single tap regardless of the number of cards. Never reads characters or window contents.
@MainActor final class DeckInput {
    private var tap:CFMachPort?, source:CFRunLoopSource?
    private var machines:[DeckBinding:VoiceHotkeyState]=[:]
    private var generation=0
    private var pressedRoutes:[DeckBinding:String]=[:]
    var route:(DeckBinding)->String? = { _ in nil }
    var fire:(String)->Void = { _ in }
    var canHandle:()->Bool = { true }
    var ready:Bool { tap.map { CGEvent.tapIsEnabled(tap:$0) && AXIsProcessTrusted() } ?? false }
    func setBindings(_ keys:Set<DeckBinding>, systemEvents:Bool=true) {
        let initial=CGEventSource.flagsState(.hidSystemState).rawValue
        if keys != Set(machines.keys) {
            generation += 1
            machines=Dictionary(uniqueKeysWithValues:keys.map { ($0,machines[$0] ?? VoiceHotkeyState(keyCode:$0.code,modifiers:$0.mods,mouseButton:$0.mouse,initialFlags:initial)) })
            pressedRoutes=pressedRoutes.filter { keys.contains($0.key) }
        }
        guard !keys.isEmpty,systemEvents,AXIsProcessTrusted() else { stopTap(); return }
        if let tap { if !CGEvent.tapIsEnabled(tap:tap) { CGEvent.tapEnable(tap:tap,enable:true) }; return }
        let types:[CGEventType]=[.keyDown,.keyUp,.flagsChanged,.leftMouseDown,.rightMouseDown,.otherMouseDown,.leftMouseUp,.rightMouseUp,.otherMouseUp,.otherMouseDragged]
        let mask=types.reduce(CGEventMask(0)) { $0 | (1<<$1.rawValue) }
        guard let port=CGEvent.tapCreate(tap:.cgSessionEventTap,place:.headInsertEventTap,options:.defaultTap,eventsOfInterest:mask,callback:{ _,type,event,data in
            guard let data else { return Unmanaged.passUnretained(event) }
            let input=Unmanaged<DeckInput>.fromOpaque(data).takeUnretainedValue()
            return MainActor.assumeIsolated { input.receive(type,event) ? nil : Unmanaged.passUnretained(event) }
        },userInfo:Unmanaged.passUnretained(self).toOpaque()) else { return }
        tap=port; source=CFMachPortCreateRunLoopSource(kCFAllocatorDefault,port,0)
        CFRunLoopAddSource(CFRunLoopGetMain(),source,.commonModes)
        CGEvent.tapEnable(tap:port,enable:true)
    }
    private func stopTap() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(),source,.commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap=nil; source=nil
    }
    private func receive(_ type:CGEventType,_ e:CGEvent)->Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            interrupt(); if let tap { CGEvent.tapEnable(tap:tap,enable:true) }; return false
        }
        let kind:VoiceHotkeyEventKind
        switch type {
        case .keyDown: kind = .down
        case .keyUp: kind = .up
        case .flagsChanged: kind = .flags
        case .leftMouseDown,.rightMouseDown,.otherMouseDown: kind = .mouseDown
        case .leftMouseUp,.rightMouseUp,.otherMouseUp: kind = .mouseUp
        default: kind = .mouse
        }
        let keyboard=[VoiceHotkeyEventKind.down,.up,.flags].contains(kind)
        let code=UInt32(clamping:e.getIntegerValueField(keyboard ? .keyboardEventKeycode:.mouseEventButtonNumber))
        let input=VoiceHotkeyEvent(kind:kind,keyCode:code,flags:e.flags.rawValue,time:Double(e.timestamp)/1e9,
                                   isRepeat:keyboard && e.getIntegerValueField(.keyboardEventAutorepeat) != 0,
                                   owned:e.getIntegerValueField(.eventSourceUserData)==VoiceHotkeyPolicy.ownEventMarker || e.getIntegerValueField(.eventSourceUnixProcessID)==Int64(ProcessInfo.processInfo.processIdentifier))
        return observe(input,allowed:!IsSecureEventInputEnabled() && canHandle())
    }
    func interrupt() {
        generation += 1; pressedRoutes.removeAll()
        for key in machines.keys { _=machines[key]?.observe(.init(kind:.interrupted)) }
    }
    func observe(_ e:VoiceHotkeyEvent,allowed:Bool)->Bool {
        guard !e.owned else { return false }
        var consumed=false
        let gen=generation
        for key in machines.keys {
            let modifier=key.mouse == nil && VoiceHotkeyPolicy.modifierCodes.contains(key.code)
            if !modifier && key.mouse==nil && key.code != e.keyCode { continue }
            let id=allowed ? route(key) : nil
            if e.kind == .mouseDown, key.mouse==e.keyCode { pressedRoutes[key]=id }
            if modifier,e.kind == .flags,key.code==e.keyCode,let flag=VoiceHotkeyPolicy.modifiers[key.code]?.flag,e.flags & flag != 0 { pressedRoutes[key]=id }
            let decision=machines[key]!.observe(e,allowed:id != nil)
            consumed = consumed || decision.consume
            if decision.fire, let id, (!modifier && key.mouse==nil || pressedRoutes[key]==id) {
                DispatchQueue.main.async { [weak self] in
                    guard let self,generation==gen,canHandle(),route(key)==id else { return }
                    fire(id)
                }
            }
            if e.kind == .mouseUp && key.mouse==e.keyCode || modifier && decision.fire { pressedRoutes.removeValue(forKey:key) }
        }
        return consumed
    }
}
