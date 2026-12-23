import AppKit
import QuartzCore
import Carbon

// Composite static cutouts on the display clock. The main run loop only
// watches for cancellation and completion, never redraws a full-screen bitmap.
private final class EggView: NSView {
    let art: EggOneArt
    private let canvas = CALayer()
    fileprivate let stage = CALayer()
    private(set) var sizePreview:CGRect?
    private let parts: [CALayer]
    private let reduced: Bool
    override func acceptsFirstMouse(for event:NSEvent?) -> Bool { window?.ignoresMouseEvents == false }
    override func resetCursorRects() {
        super.resetCursorRects()
        if window?.ignoresMouseEvents == false {addCursorRect(bounds,cursor:.openHand)}
    }
    init(art:EggOneArt, size:CGSize, softenEdge:Bool) {
        self.art=art
        reduced=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        parts=art.sprites.map { sprite in
            let layer=CALayer()
            layer.bounds=CGRect(origin:.zero,size:sprite.size)
            layer.anchorPoint=CGPoint(x:sprite.pivot.x/sprite.size.width,y:1-sprite.pivot.y/sprite.size.height)
            layer.contents=sprite.image
            layer.minificationFilter = .trilinear
            layer.opacity=0
            return layer
        }
        super.init(frame:CGRect(origin:.zero,size:size))
        canvas.frame=bounds
        canvas.masksToBounds=true
        if softenEdge {
            let mask=CAGradientLayer()
            mask.frame=bounds
            mask.colors=[NSColor.clear.cgColor,NSColor.black.cgColor]
            mask.startPoint=CGPoint(x:0.5,y:0)
            mask.endPoint=CGPoint(x:0.5,y:0.11)
            canvas.mask=mask
        }
        stage.anchorPoint=CGPoint(x:0.5,y:0)
        stage.frame=bounds
        stage.masksToBounds=true
        canvas.addSublayer(stage)
        parts.forEach {stage.addSublayer($0)}
        layer=canvas
        wantsLayer=true
    }
    required init?(coder:NSCoder) {nil}
    override var isOpaque:Bool {false}

    private func point(_ pose:EggOneArt.Pose, scale:CGFloat) -> CGPoint {
        CGPoint(x:stage.bounds.midX+(pose.point.x-460)*scale,y:(920-pose.point.y)*scale)
    }
    private func transform(_ pose:EggOneArt.Pose, scale:CGFloat) -> CATransform3D {
        let factor=scale*pose.scale
        return CATransform3DScale(CATransform3DMakeRotation(-pose.rotation,0,0,1),factor,factor*pose.opening,1)
    }

    // During a slider sweep the transparent panel stays fixed on the display.
    // Retarget one composited layer from its current presentation, without
    // resizing a window or reconstructing the individual poses on every input.
    func showSize(_ rect:CGRect, from previous:CGRect?=nil, duration:CFTimeInterval) {
        let fresh=sizePreview==nil
        let origin=previous ?? sizePreview ?? rect
        if !fresh && rect==sizePreview && stage.animation(forKey:"resize")==nil {return}
        func center(_ r:CGRect) -> CGPoint {CGPoint(x:r.midX,y:r.minY)}
        func zoom(_ r:CGRect) -> CATransform3D {
            let factor=min(r.width/810,r.height/920)
            return CATransform3DMakeScale(factor,factor,1)
        }
        let current=fresh ? nil : stage.presentation()
        let start=current?.position ?? center(origin)
        let startTransform=current?.transform ?? zoom(origin)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if fresh {
            stage.bounds=CGRect(x:0,y:0,width:920,height:920)
            holdPose()
        }
        sizePreview=rect
        stage.position=center(rect)
        stage.transform=zoom(rect)
        if !reduced && duration>0 && origin != rect {
            let position=CABasicAnimation(keyPath:"position")
            position.fromValue=NSValue(point:start)
            position.toValue=NSValue(point:stage.position)
            let scale=CABasicAnimation(keyPath:"transform")
            scale.fromValue=NSValue(caTransform3D:startTransform)
            scale.toValue=NSValue(caTransform3D:stage.transform)
            let resize=CAAnimationGroup()
            resize.animations=[position,scale]
            resize.duration=duration
            resize.timingFunction=CAMediaTimingFunction(name:.easeOut)
            stage.add(resize,forKey:"resize")
        }
        CATransaction.commit()
    }

    // Keep the same point of the artwork under the pointer throughout a drag.
    func showPlacement() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stage.removeAnimation(forKey:"resize")
        sizePreview=nil
        stage.transform=CATransform3DIdentity
        stage.frame=bounds
        holdPose()
        CATransaction.commit()
    }
    private func holdPose() {
        canvas.removeAnimation(forKey:"retire")
        let scale=min(stage.bounds.width/810,stage.bounds.height/920)
        // Hold the exact starting pose of the exit, so the sticker does
        // not shift on release or restart its entrance on the next grab.
        let poses=art.poses(at:EggOneArt.exitStart,reduced:reduced)
        canvas.mask?.frame=bounds
        for (layer,pose) in zip(parts,poses) {
            layer.removeAnimation(forKey:"play")
            layer.position=point(pose,scale:scale)
            layer.transform=transform(pose,scale:scale)
            layer.opacity=Float(pose.opacity)
        }
    }

    // End the current reaction in-place before the next one rises. The
    // existing expression keeps moving during the short, click-through exit.
    func retire(after delay:Double, duration:Double) {
        let motion=CAAnimationGroup()
        let fade=CABasicAnimation(keyPath:"opacity")
        fade.fromValue=1
        fade.toValue=0
        let drop=CABasicAnimation(keyPath:"transform.translation.y")
        drop.fromValue=0
        drop.toValue = -bounds.height*0.22
        motion.animations=reduced ? [fade]:[fade,drop]
        motion.duration=duration
        motion.beginTime=canvas.convertTime(CACurrentMediaTime(),from:nil)+delay
        motion.timingFunction=CAMediaTimingFunction(name:.easeIn)
        motion.isRemovedOnCompletion=false
        motion.fillMode = .forwards
        canvas.add(motion,forKey:"retire")
    }

    func animate(clock:EggOneClock, now:TimeInterval) {
        let scale=min(stage.bounds.width/810,stage.bounds.height/920)
        let spread=max(0,(stage.bounds.width/scale-920)/2)
        var sample=clock, time=now
        var frames=[[EggOneArt.Pose]]()
        repeat {
            frames.append(art.poses(at:sample.phase,reduced:reduced,accent:sample.beat(at:time),spread:spread))
            time += 1.0/60
            sample.advance(time)
        } while sample.phase < EggOneArt.duration
        frames.append(art.poses(at:EggOneArt.duration,reduced:reduced,spread:spread))
        let duration=Double(frames.count-1)/60
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i,part) in parts.enumerated() {
            // The model layer must not flash its held pose when playback ends.
            part.opacity=0
            let poses=frames.map { $0[i] }
            guard poses.contains(where:{$0.opacity>0}) else { part.removeAllAnimations(); continue }
            func track(_ key:String, _ values:[Any]) -> CAKeyframeAnimation {
                let animation=CAKeyframeAnimation(keyPath:key)
                animation.values=values
                animation.duration=duration
                animation.calculationMode = .linear
                return animation
            }
            let motion=CAAnimationGroup()
            motion.animations=[
                track("position",poses.map { NSValue(point:point($0,scale:scale)) }),
                track("transform",poses.map { NSValue(caTransform3D:transform($0,scale:scale)) }),
                track("opacity",poses.map { NSNumber(value:$0.opacity) })
            ]
            motion.duration=duration
            motion.isRemovedOnCompletion=true
            part.add(motion,forKey:"play")
        }
        CATransaction.commit()
    }
}

// No queue of popups. A second press adds a beat, or brings the character back
// from the exact frame where she was leaving.
struct EggOneClock {
    private(set) var phase = 0.0
    private var previous: TimeInterval
    private var returning = false
    private var reacted: TimeInterval?
    init(start: TimeInterval, exiting:Bool=false) {
        previous=start
        if exiting {phase=EggOneArt.exitStart}
    }
    mutating func advance(_ now: TimeInterval) {
        let dt = max(0, now - previous)
        previous = now
        if returning {
            phase = max(1.55, phase - dt*1.55)
            if phase <= 1.55 { returning = false }
        } else {
            phase += dt
        }
    }
    @discardableResult mutating func react(_ now: TimeInterval) -> Bool {
        advance(now)
        if phase >= EggOneArt.duration { self = EggOneClock(start:now); return true }
        guard phase > 0.54, now - (reacted ?? -.infinity) > 0.27 else { return false }
        if phase > 1.55 { returning = true }
        reacted = now
        return true
    }
    func beat(at now:TimeInterval) -> TimeInterval? { reacted.map { now-$0 } }
}

// Legacy presets use a three-by-three grid.
typealias EggAnchor = CharacterAnchor
extension CharacterAnchor {
    init(legacy position:Int = 8) {
        let p=(0...8).contains(position) ? position : 8
        self.init(x:CGFloat(p%3)/2,y:CGFloat(p/3)/2)
    }
    init(_ prefs:[String:Any]?) {
        self = CharacterAnchor(saved:prefs) ?? CharacterAnchor(legacy:prefs?["position"] as? Int ?? 8)
    }
    func frame(in area:CGRect, size:Int) -> CGRect {
        let w=CGFloat(min(EggOne.sizeRange.upperBound,max(EggOne.sizeRange.lowerBound,size)))
        return frame(in:area,dimensions:CGSize(width:w,height:w))
    }
}

enum EggMode: String {case fixed, random}

// Use the same size curve when scrubbing, playing and dropping a sticker.
// A windowed point is still a point at small sizes. At the upper end let
// the available canvas grow through the Dock and menu bar and converge on
// the full display's bottom centre. Keep the artwork's aspect ratio intact.
private struct EggSizing {
    let display:CGRect
    let visible:CGRect
    var limit:CGFloat {min(display.height,display.width*920/810)}
    var maxPercent:Int {max(51,Int((limit*100/224).rounded()))}
    private var start:CGFloat {floor(min(limit*0.52,min(visible.width,visible.height)*0.65))}
    private func blend(_ size:Int) -> CGFloat {
        let t=min(1,max(0,(CGFloat(size)-start)/max(1,limit-start)))
        return t*t*(3-2*t)
    }
    func area(_ size:Int) -> CGRect {
        let f=blend(size)
        if f==0 {return visible}
        let height=min(CGFloat(size),limit)
        let width=max(height*810/920,visible.width+(display.width-visible.width)*f)
        let availableHeight=max(height,visible.height+(limit-visible.height)*f)
        let x=min(display.maxX-width,visible.minX+(display.minX-visible.minX)*f)
        let y=min(display.maxY-availableHeight,visible.minY+(display.minY-visible.minY)*f)
        return CGRect(x:x,y:y,width:width,height:availableHeight)
    }
    func frame(_ size:Int, anchor:EggAnchor, avoiding buddy:CGRect?) -> CGRect {
        let f=blend(size)
        if f==0 {return EggOne.placement(in:visible,avoiding:buddy,anchor:anchor,size:size)}
        let work=area(size)
        let height=min(CGFloat(size),limit)
        let width=min(work.width,height+max(0,work.width-height)*f)
        let dimensions=CGSize(width:width,height:height)
        let frame=anchor.frame(in:work,dimensions:dimensions)
        guard anchor.display==nil, let buddy else {return frame}
        // Fade the small sticker's avoidance offset instead of flipping sides
        // when a larger sticker can no longer fit next to the companion.
        let original=anchor.frame(in:visible,size:Int(start))
        let clear=EggOne.placement(in:visible,avoiding:buddy,anchor:anchor,size:Int(start))
        let dx=(clear.minX-original.minX)*(1-f)
        let dy=(clear.minY-original.minY)*(1-f)
        return CGRect(x:max(work.minX,min(work.maxX-frame.width,frame.minX+dx)).rounded(),
                      y:max(work.minY,min(work.maxY-frame.height,frame.minY+dy)).rounded(),
                      width:frame.width,height:frame.height)
    }
}

// One physical key has one owner. Shared slots follow the current
// playback mode. Direct bindings never change the selection or consume a draw.
private enum EggTrigger: Equatable {
    case shared
    case sticker(EggExpression)
}

private struct EggBindings {
    static let initial = ["main1":"Digit1","main2":"Digit2","main3":"Digit3"]
    static let sharedSlots = Set((1...10).map { "main" + String($0) })
    private static let positions:[Int64:String] = {
        var map=KeyBuddy.keys.filter { !(53...63).contains($0.key) }
        map[114]="Insert"
        map[119]="End"
        for (digit,key) in [82,83,84,85,86,87,88,89,91,92].enumerated() {
            map[Int64(key)]="Digit"+String(digit)
        }
        return map
    }()
    let slots:[String:String]
    private let actions:[String:EggTrigger]
    init?(_ slots:[String:String]) {
        guard !slots.isEmpty, slots.count<=Self.sharedSlots.count+EggExpression.allCases.count else {return nil}
        var result=[String:EggTrigger]()
        for (slot,code) in slots {
            guard Self.positions.values.contains(code), result[code]==nil else {return nil}
            if Self.sharedSlots.contains(slot) {result[code] = .shared}
            else if let id=EggExpression(rawValue:slot) {result[code] = .sticker(id)}
            else {return nil}
        }
        self.slots=slots
        actions=result
    }

    func trigger(for event:CGEvent) -> EggTrigger? {
        guard event.type == .keyDown,
              event.getIntegerValueField(.keyboardEventAutorepeat)==0,
              event.flags.intersection([.maskCommand,.maskAlternate,.maskControl,.maskShift]).isEmpty,
              let code=Self.positions[event.getIntegerValueField(.keyboardEventKeycode)] else {return nil}
        // macOS also sets the Fn flag on dedicated arrows and function keys.
        if event.flags.contains(.maskSecondaryFn), !code.hasPrefix("Arrow"), !code.hasPrefix("F"),
           !["Insert","Home","PageUp","Delete","End","PageDown"].contains(code) {return nil}
        return actions[code]
    }
}

// Looking ahead for decoding is not a draw. Only a new playback consumes
// the next sticker. Keep the last one away from the next round's first slot.
struct EggShuffle {
    private(set) var remaining=[EggExpression]()
    mutating func peek(after previous:EggExpression?) -> EggExpression {
        if remaining.isEmpty {
            remaining=EggExpression.allCases.shuffled()
            if remaining.last==previous,remaining.count>1 {
                remaining.swapAt(Int.random(in:0..<(remaining.count-1)),remaining.count-1)
            }
        }
        return remaining.last!
    }
    mutating func consume() {remaining.removeLast()}
}

final class EggOne {
    private let defaults: UserDefaults
    private let directory: URL
    private let preference = "NuPhyLab.EggOne.Enabled"
    private let unlockedKey = "NuPhyLab.EggOne.Revealed"
    private let placementKey = "NuPhyLab.EggOne.Placement"
    private let expressionKey = "NuPhyLab.EggOne.Expression"
    private let modeKey = "NuPhyLab.EggOne.Mode"
    private var expression: EggExpression
    private var mode:EggMode
    private var shuffle=EggShuffle()
    private var upcoming:EggOneArt?
    private var warming:EggExpression?
    private let decoder=DispatchQueue(label:"lab.egg.next",qos:.userInitiated)
    private var replayAt:TimeInterval?
    private var pending:EggTrigger = .shared
    private let keysPreference="NuPhyLab.EggOne.Bindings"
    private var bindings:EggBindings
    private var editingKeys=false
    private static let firstKeys=EggBindings(EggBindings.initial)!
    static let sizeRange=112...16384
    private var fullScreen:Bool
    private var revealed: Bool
    private var premiere = false
    private var anchor: EggAnchor
    private var size: Int
    var onChange: (_ placed:Bool) -> Void = {_ in}
    private var positioning:Bool {panel?.positioning == true}
    private var resizing=false
    private var sweepStart:Int?
    private var pointer: () -> CGPoint = { NSEvent.mouseLocation }
    private var holding: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }
    private var enabled: Bool
    private var added = false
    private var available = true
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var localMonitor: Any?
    private var art: EggOneArt?
    private var panel: CharacterPanel?
    private var clock: EggOneClock?
    private var timer: Timer?
    var avoidFrame: () -> CGRect? = { nil }
    var canPlay: () -> Bool = { true }
    private let allowed: () -> Bool
    private let secure: () -> Bool

    init(defaults:UserDefaults = .standard, directory:URL? = nil,
         allowed:@escaping () -> Bool = { CGPreflightListenEventAccess() },
         secure:@escaping () -> Bool = { IsSecureEventInputEnabled() }) {
        self.defaults = defaults
        self.directory = directory ?? Bundle.main.resourceURL!.appendingPathComponent("ui/dist/egg-one")
        self.allowed = allowed
        self.secure = secure
        enabled = defaults.bool(forKey:preference)
        revealed = defaults.bool(forKey:unlockedKey)
        expression = EggExpression(rawValue:defaults.string(forKey:expressionKey) ?? "") ?? .cheer
        mode = EggMode(rawValue:defaults.string(forKey:modeKey) ?? "") ?? .fixed
        let placement = defaults.dictionary(forKey:placementKey)
        anchor = EggAnchor(placement)
        let width=placement?["size"] as? Int ?? 224
        size=Self.sizeRange.contains(width) ? width : 224
        fullScreen=placement?["fullScreen"] as? Bool ?? false
        bindings=EggBindings(defaults.dictionary(forKey:keysPreference) as? [String:String] ?? [:]) ?? Self.firstKeys
    }

    func setAdded(_ value:Bool) {
        if !value && enabled { setEnabled(false) }
        guard added != value else { return }
        added = value
        // Adding a sidebar shortcut is not consent to start listening.
        // Only a saved, explicit opt-in enables the trigger.
        reconcile()
    }
    func setSessionAvailable(_ value:Bool) {
        guard available != value else { return }
        available = value
        reconcile()
    }
    private func setEnabled(_ value:Bool) {
        dismiss()
        enabled = value
        editingKeys=false
        defaults.set(value,forKey:preference)
        reconcile()
    }
    // Hold the displayed sticker for sizing and placement, never draw a new
    // one merely because a slider moved or the settings page requested status.
    private func prepareArt() {
        guard art == nil else {return}
        let sticker:EggExpression = revealed ? expression : .cheer
        art=EggOneArt(directory:directory,expression:sticker)
        if art == nil, sticker != .cheer {
            expression = .cheer
            art=EggOneArt(directory:directory)
        }
    }
    private func warmNext() {
        guard mode == .random, revealed, enabled, available, added, upcoming==nil, warming==nil else {return}
        let id=shuffle.peek(after:art?.expression ?? expression)
        warming=id
        let folder=directory
        decoder.async { [weak self] in
            let next=EggOneArt(directory:folder,expression:id)
            DispatchQueue.main.async {
                guard let self, self.warming==id else {return}
                self.warming=nil
                self.upcoming=next
            }
        }
    }
    private func drawNext() {
        let id=shuffle.peek(after:art?.expression ?? expression)
        // A key can arrive before the very first background decode completes.
        let next=upcoming ?? EggOneArt(directory:directory,expression:id)
        upcoming=nil
        warming=nil
        shuffle.consume()
        if let next {art=next}
        warmNext()
    }
    private func choose(_ next:EggExpression, mode nextMode:EggMode) {
        guard nextMode != mode || next != expression else {return}
        let fixedArt=art?.expression == next ? art : EggOneArt(directory:directory,expression:next)
        guard let fixedArt else {return}
        dismiss()
        mode=nextMode
        expression=next
        defaults.set(mode.rawValue,forKey:modeKey)
        defaults.set(expression.rawValue,forKey:expressionKey)
        art=enabled && available ? fixedArt : nil
        upcoming=nil
        warming=nil
        shuffle=EggShuffle()
        warmNext()
    }
    private func reconcile() {
        guard added, available, enabled else { shutdown(); return }
        prepareArt()
        warmNext()
        guard allowed() else { listenInApp(); return }
        if let tap, CFMachPortIsValid(tap) {
            if !CGEvent.tapIsEnabled(tap:tap) { CGEvent.tapEnable(tap:tap,enable:true) }
            return
        }
        disconnect()
        let callback: CGEventTapCallBack = { _,type,event,context in
            if let context {
                let host = Unmanaged<EggOne>.fromOpaque(context).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let tap = host.tap { CGEvent.tapEnable(tap:tap,enable:true) }
                } else if type == .keyDown,let action=host.trigger(for:event) {
                    // Resolve only mapped keys. Never retain the event or block input.
                    DispatchQueue.main.async { [weak host] in host?.pressed(action) }
                }
            }
            return Unmanaged.passUnretained(event)
        }
        guard let port = CGEvent.tapCreate(tap:.cgSessionEventTap,place:.tailAppendEventTap,options:.listenOnly,
            eventsOfInterest:CGEventMask(1) << CGEventType.keyDown.rawValue,callback:callback,
            userInfo:Unmanaged.passUnretained(self).toOpaque()) else {listenInApp();return}
        let runSource = CFMachPortCreateRunLoopSource(nil,port,0)
        tap = port
        source = runSource
        CFRunLoopAddSource(CFRunLoopGetMain(),runSource,.commonModes)
        CGEvent.tapEnable(tap:port,enable:true)
    }
    // Without global Input Monitoring, the surprise can still be discovered
    // inside Lab. Never subscribe to both forms of the same key event.
    private func listenInApp() {
        guard localMonitor == nil else {return}
        disconnect()
        localMonitor=NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
            if let key=event.cgEvent, let action=self?.trigger(for:key) { self?.pressed(action) }
            return event
        }
    }
    private func trigger(for event:CGEvent) -> EggTrigger? {
        guard added, enabled, available, !editingKeys, !premiere, !secure() else {return nil}
        return (revealed ? bindings : Self.firstKeys).trigger(for:event)
    }
    private func disconnect() {
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        localMonitor = nil
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(),source,.commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        source = nil
        tap = nil
    }

    private func pressed(_ action:EggTrigger = .shared) {
        guard enabled, !editingKeys else {return}
        play(action)
    }
    static func placement(in area:CGRect, avoiding buddy:CGRect?, anchor:EggAnchor=EggAnchor(), size:Int=224) -> CGRect {
        let frame=anchor.frame(in:area,size:size)
        // Only automatically chosen positions should shift around the cat.
        guard anchor.display==nil, let buddy,frame.intersects(buddy) else {return frame}
        let candidates = [frame.offsetBy(dx:buddy.minX-frame.maxX,dy:0),
                          frame.offsetBy(dx:buddy.maxX-frame.minX,dy:0),
                          frame.offsetBy(dx:0,dy:buddy.minY-frame.maxY),
                          frame.offsetBy(dx:0,dy:buddy.maxY-frame.minY)]
        return candidates.first(where:{area.contains($0) && !$0.intersects(buddy)}) ?? frame
    }
    private func screen(at pt:CGPoint, useSaved:Bool) -> NSScreen? {
        CharacterAnchor.screen(at:pt,saved:useSaved ? anchor.display : nil)
    }
    private static func sizing(_ display:NSScreen) -> EggSizing {
        EggSizing(display:display.frame,visible:display.visibleFrame)
    }
    private func maxPercent() -> Int {
        guard let screen=screen(at:pointer(),useSaved:true) else {return 400}
        return Self.sizing(screen).maxPercent
    }
    private func playbackFrame(_ display:NSScreen) -> CGRect {
        if fullScreen || premiere {return display.frame}
        return Self.sizing(display).frame(size,anchor:anchor,avoiding:avoidFrame())
    }
    private func savePlacement() {
        var values=anchor.saved
        values["size"]=size
        values["fullScreen"]=fullScreen
        defaults.set(values,forKey:placementKey)
    }
    private func makePanel(_ frame:CGRect, view:EggView) -> CharacterPanel {
        let overlay=CharacterPanel(title:"NuPhy Lab · Easter Egg 1",frame:frame,view:view)
        panel=overlay
        return overlay
    }
    private func play(_ action:EggTrigger = .shared, fromSwitch:Bool=false) {
        guard added, enabled, available, !editingKeys, !positioning, !resizing, panel?.releasedAt == nil, canPlay(), !secure() else { return }
        let direct:EggExpression?
        if case .sticker(let id)=action, revealed {direct=id} else {direct=nil}
        if clock != nil {
            // The reveal plays once to completion, even if the user keeps typing.
            guard !premiere else {return}
            let now=ProcessInfo.processInfo.systemUptime
            let next=direct ?? (mode == .fixed ? expression : nil)
            if replayAt != nil {pending=action;return}
            if next == nil || next != (panel?.contentView as? EggView)?.art.expression, let clock {
                // Merge a burst into one follow-up, keeping the latest intent.
                pending=action
                let delay=max(0,0.72-clock.phase)
                let duration=min(0.18,max(0,EggOneArt.duration-clock.phase))
                (panel?.contentView as? EggView)?.retire(after:delay,duration:duration)
                replayAt=now+delay+duration
                return
            }
            if clock?.react(now)==true, let clock {
                (panel?.contentView as? EggView)?.animate(clock:clock,now:now)
            }
            return
        }
        guard let screen=screen(at:pointer(),useSaved:revealed && !fromSwitch) else {return}
        prepareArt()
        if direct == nil && mode == .random && revealed && !fromSwitch {drawNext()}
        // A direct reaction belongs to this window only. Keep the normal art
        // and the prefetched shuffle round untouched for the next shared key.
        let sticker:EggOneArt?
        if let direct, direct != art?.expression {
            sticker = upcoming?.expression == direct ? upcoming : EggOneArt(directory:directory,expression:direct)
        } else {sticker=art}
        guard let sticker else {return}
        premiere = !revealed
        let frame=fromSwitch ? screen.frame : playbackFrame(screen)
        let view=EggView(art:sticker,size:frame.size,softenEdge:!premiere && !fullScreen && !fromSwitch && frame.minY>screen.visibleFrame.minY)
        let overlay=makePanel(frame,view:view)
        let now=ProcessInfo.processInfo.systemUptime
        let timeline=EggOneClock(start:now)
        clock=timeline
        view.animate(clock:timeline,now:now)
        overlay.orderFrontRegardless()
        startTimer(rate:30)
    }
    // Keep the decoded art and window during a slider sweep, even when the
    // keyboard trigger is off. No tap is created by an explicit preview.
    private func showAdjustment(move:Bool=false, from previous:CGRect?=nil) {
        guard available, !positioning, !editingKeys, (!move || !fullScreen), canPlay(), !secure(),
              let display=screen(at:pointer(),useSaved:true) else {return}
        replayAt=nil
        prepareArt()
        guard let art else {return}
        let frame=playbackFrame(display)
        let window=move ? frame : display.frame
        let overlay:CharacterPanel
        let view:EggView
        if let panel,let current=panel.contentView as? EggView,current.art === art,
           clock==nil, (current.sizePreview==nil)==move {
            overlay=panel
            if panel.releasedAt != nil {panel.endPlacement()}
            view=current
            current.layer?.mask=nil
            if overlay.frame != window {overlay.setFrame(window,display:false)}
        } else {
            if panel != nil {dismiss()}
            view=EggView(art:art,size:window.size,softenEdge:false)
            overlay=makePanel(window,view:view)
        }
        clock=nil
        if move {
            view.showPlacement()
            overlay.placementArea={ [size] screen in Self.sizing(screen).area(size) }
            overlay.beginPlacement()
        } else {
            let local=frame.offsetBy(dx:-window.minX,dy:-window.minY)
            let initial=previous?.offsetBy(dx:-window.minX,dy:-window.minY)
            view.showSize(local,from:initial,duration:previous==nil ? 0.075 : 0.22)
        }
        resizing = !move
        if !overlay.isVisible {overlay.orderFrontRegardless()}
        startTimer(rate:60)
        if resizing && !holding() {finishAdjustment()}
    }
    private func finishAdjustment() {
        guard let panel else {dismiss();return}
        sweepStart=nil
        let placed=positioning
        resizing=false
        panel.holdPreview { [weak self] in
            guard let self else {return}
            self.startTimer(rate:60)
            self.onChange(false)
        }
        startTimer(rate:30)
        if placed {onChange(true)}
    }
    private func movePlacement() {
        guard let panel else {return}
        switch panel.movePlacement(pointer:pointer(),holding:holding()) {
        case .moving:break
        case .cancelled:dismiss()
        case .dropped(let target):
            anchor=target
            savePlacement()
            finishAdjustment()
        }
    }
    private func startTimer(rate:Double) {
        if timer?.timeInterval == 1.0/rate {return}
        timer?.invalidate()
        let next=Timer(timeInterval:1.0/rate, repeats:true) { [weak self] _ in self?.tick() }
        timer=next
        RunLoop.main.add(next,forMode:.common)
    }
    private func tick() {
        guard available, canPlay(), !secure() else {dismiss();return}
        if positioning {movePlacement();return}
        if resizing {if !holding() {finishAdjustment()};return}
        let now=ProcessInfo.processInfo.systemUptime
        if let replayAt {
            // If the old animation ends between display ticks the queued
            // trigger still wins, even on the final frame of the old exit.
            if now>=replayAt {
                let action=pending
                dismiss()
                play(action)
            }
            return
        }
        if clock==nil,let panel,let view=panel.contentView as? EggView {
            guard panel.exitElapsed(at:now) != nil else {return}
            if panel.canRegrab {
                panel.lockPreview()
                onChange(false)
            }
            let exit=EggOneClock(start:now,exiting:true)
            clock=exit
            view.animate(clock:exit,now:now)
            return
        }
        clock?.advance(now)
        guard let clock else {dismiss();return}
        guard clock.phase >= EggOneArt.duration else {return}
        // Only a completed full-screen playback earns the reveal. A lock,
        // cancellation or quit during the animation leaves it available.
        if premiere {
            revealed=true
            defaults.set(true,forKey:unlockedKey)
            if mode == .fixed && art?.expression != expression {art=nil}
            warmNext()
        }
        dismiss()
    }
    private func dismiss() {
        let notify=premiere || positioning || panel?.canRegrab == true
        replayAt=nil
        pending = .shared
        resizing=false
        sweepStart=nil
        premiere=false
        timer?.invalidate()
        timer=nil
        clock=nil
        panel?.endPlacement()
        panel?.orderOut(nil)
        panel=nil
        if !enabled {art=nil}
        if notify {onChange(false)}
    }
    func shutdown() {
        editingKeys=false
        disconnect()
        dismiss()
        warming=nil
        upcoming=nil
        art=nil
    }
    func command(_ body:[String:Any]) -> [String:Any] {
        let op = body["op"] as? String
        if added {
            switch op {
            case "enable":
                if let next = body["value"] as? Bool, next != enabled {
                    setEnabled(next)
                    // Only an explicit off-to-on action starts the welcome.
                    // Reopening Lab or restoring a saved preference stays quiet.
                    if next {play(fromSwitch:true)}
                }
            case "status","permission":
                if enabled { reconcile() }
            case "editKeys" where revealed && !premiere && !positioning:
                if let value=body["value"] as? Bool {
                    if value {dismiss()}
                    editingKeys=value && available
                }
            case "keys" where revealed && editingKeys && available && !premiere && !positioning:
                // End capture in the same operation so the next key can play.
                editingKeys=false
                if let slots=body["slots"] as? [String:String],let validated=EggBindings(slots) {
                    bindings=validated
                    defaults.set(validated.slots,forKey:keysPreference)
                }
            case "select" where revealed && !premiere && !positioning:
                if let id=body["value"] as? String, let next=EggExpression(rawValue:id) {
                    choose(next,mode:.fixed)
                }
            case "mode" where revealed && !premiere && !positioning:
                if let id=body["value"] as? String, let option=EggMode(rawValue:id) {
                    choose(expression,mode:option)
                }
            case "size" where revealed && !premiere && !positioning:
                if let width=body["size"] as? Int,Self.sizeRange.contains(width) {
                    if width != size || fullScreen {size=width;fullScreen=false;savePlacement()}
                    showAdjustment()
                }
            case "fullScreen" where revealed && !premiere && !positioning && !editingKeys:
                if let value=body["value"] as? Bool {
                    let previous=resizing ? nil : screen(at:pointer(),useSaved:true).map(playbackFrame)
                    if value, let sweepStart {size=sweepStart}
                    fullScreen=value
                    savePlacement()
                    showAdjustment(from:previous)
                }
            case "sizeStart" where revealed && !premiere && !positioning:
                showAdjustment()
                if resizing {sweepStart=size}
            case "reset" where revealed && !premiere && !positioning:
                dismiss()
                anchor=EggAnchor()
                size=224
                fullScreen=false
                defaults.removeObject(forKey:placementKey)
                showAdjustment()
            case "move":
                if revealed && !premiere {showAdjustment(move:true)}
            case "cancel":
                editingKeys=false
                if positioning || resizing || panel?.releasedAt != nil {dismiss()}
            case "preview" where revealed && !premiere && enabled && !positioning:
                if mode == .fixed || clock==nil || panel?.releasedAt != nil {dismiss()}
                play()
            default: break
            }
        }
        let open=added && revealed && !premiere
        var status:[String:Any]=["enabled":added && enabled,"permission":allowed(),"visible":panel != nil,
                "listening":tap.map { CGEvent.tapIsEnabled(tap:$0) } ?? false, "revealed":open]
        if open {
            status["expression"]=expression.rawValue
            status["mode"]=mode.rawValue
            status["positioning"]=positioning
            status["placed"]=panel?.canRegrab == true
            status["custom"]=anchor != EggAnchor()
            status["size"]=size
            status["fullScreen"]=fullScreen
            status["maxPercent"]=maxPercent()
            status["slots"]=bindings.slots
            status["editingKeys"]=editingKeys
        }
        return status
    }
}
