import AppKit

// Coordinates are the centre of the overlay, relative to the visible display
// area, measured from its top left. A missing display follows the pointer.
struct CharacterAnchor: Equatable {
    let x, y: CGFloat
    let display: String?

    init(x:CGFloat,y:CGFloat,display:String?=nil) {
        self.x=x
        self.y=y
        self.display=display
    }
    init?(saved:[String:Any]?) {
        guard let x=saved?["x"] as? Double, let y=saved?["y"] as? Double,
              (0...1).contains(x), (0...1).contains(y) else {return nil}
        self.init(x:x,y:y,display:saved?["display"] as? String)
    }
    init(at centre:CGPoint, in area:CGRect, display:String?=nil) {
        self.init(x:max(0,min(1,(centre.x-area.minX)/max(1,area.width))),
                  y:max(0,min(1,(area.maxY-centre.y)/max(1,area.height))),display:display)
    }
    var saved:[String:Any] {
        var values:[String:Any]=["x":Double(x),"y":Double(y)]
        values["display"]=display
        return values
    }
    func frame(in area:CGRect, dimensions:CGSize) -> CGRect {
        let scale=min(1,area.width/max(1,dimensions.width),area.height/max(1,dimensions.height))
        let w=(dimensions.width*scale).rounded(.down),h=(dimensions.height*scale).rounded(.down)
        let left=max(area.minX,min(area.maxX-w,area.minX+x*area.width-w/2))
        let bottom=max(area.minY,min(area.maxY-h,area.maxY-y*area.height-h/2))
        return CGRect(x:left.rounded(),y:bottom.rounded(),width:w,height:h)
    }
    static func displayID(_ screen:NSScreen) -> String? {
        guard let number=screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else {return nil}
        guard let uuid=CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() else {return String(number)}
        return CFUUIDCreateString(nil,uuid) as String
    }
    static func screen(at pt:CGPoint, saved:String?=nil) -> NSScreen? {
        if let id=saved, let screen=NSScreen.screens.first(where:{displayID($0)==id}) {return screen}
        return NSScreen.screens.first(where:{$0.frame.contains(pt)}) ?? NSScreen.main
    }
}

// All characters use the same window-space grab offset. Only the position
// button opens a placement session. A size preview never grants a grab.
final class CharacterPanel: NSPanel {
    static let previewDuration:TimeInterval=2
    enum DragResult {case moving, cancelled, dropped(CharacterAnchor)}
    private var outline:CAShapeLayer?
    private var offset:CGPoint?
    private var deadline:TimeInterval=0
    private var onRegrab:(()->Void)?
    // Only an interactive resident opts into presses after placement.
    var onPress: ((NSEvent) -> Void)?
    private(set) var releasedAt:TimeInterval?
    var positioning:Bool {outline != nil}
    var canRegrab:Bool {onRegrab != nil}
    // A resident can reserve transparent space for adjacent controls. Grab,
    // constrain and save just the portrait, in bottom-left window coordinates.
    var placementBounds: CGRect?
    // A large sticker can extend past the work area as it approaches full screen.
    var placementArea: ((NSScreen) -> CGRect)?
    var placementFrame: CGRect {
        guard let placementBounds else { return frame }
        return placementBounds.offsetBy(dx:frame.minX,dy:frame.minY)
    }
    func trackPlacementHit(_ point:CGPoint) {
        guard placementBounds != nil, offset == nil, positioning || canRegrab else { return }
        let ignore = !placementFrame.contains(point)
        if ignoresMouseEvents != ignore { ignoresMouseEvents=ignore }
    }
    override var canBecomeKey:Bool {false}
    override var canBecomeMain:Bool {false}

    init(title:String,frame:CGRect,view:NSView) {
        super.init(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        self.title=title
        isOpaque=false
        backgroundColor = .clear
        hasShadow=false
        isMovable=false
        ignoresMouseEvents=true
        hidesOnDeactivate=false
        isReleasedWhenClosed=false
        isExcludedFromWindowsMenu=true
        collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        level = .floating
        contentView=view
        setFrame(frame,display:false)
    }
    func beginPlacement() {
        guard let view=contentView else {return}
        endPlacement()
        deadline=ProcessInfo.processInfo.systemUptime+45
        ignoresMouseEvents=false
        if view.layer==nil {view.wantsLayer=true}
        let border=CAShapeLayer()
        let region = placementBounds.map { view.convert($0,from:nil) } ?? view.bounds
        border.path=CGPath(roundedRect:region.insetBy(dx:2,dy:2),cornerWidth:12,cornerHeight:12,transform:nil)
        border.lineDashPattern=[5,4]
        border.strokeColor=NSColor.white.cgColor
        border.fillColor=nil
        border.shadowColor=NSColor.black.cgColor
        border.shadowOpacity=0.8
        border.shadowOffset = .zero
        border.shadowRadius=1.5
        view.layer?.addSublayer(border)
        outline=border
        invalidateCursorRects(for:view)
    }
    override func sendEvent(_ event:NSEvent) {
        if !ignoresMouseEvents && event.type == .leftMouseDown && (positioning || canRegrab) {
            guard exitElapsed(at:ProcessInfo.processInfo.systemUptime) == nil else {return}
            let p=event.locationInWindow
            if let placementBounds, !placementBounds.contains(p) {return}
            // Reuse this very press, including an off-centre grab. Waiting for
            // a second mouseDown would make the first drag after a drop fail.
            let resume=onRegrab
            if resume != nil {beginPlacement()}
            offset=CGPoint(x:(placementBounds?.midX ?? frame.width/2)-p.x,
                           y:(placementBounds?.midY ?? frame.height/2)-p.y)
            resume?()
            return
        }
        if !ignoresMouseEvents, event.type == .leftMouseDown, let onPress {
            onPress(event)
            return
        }
        super.sendEvent(event)
    }
    func movePlacement(pointer:CGPoint,holding:Bool) -> DragResult {
        guard positioning,ProcessInfo.processInfo.systemUptime<deadline else {return .cancelled}
        guard let offset else {return .moving}
        guard let display=CharacterAnchor.screen(at:pointer) else {return .cancelled}
        let area=placementArea?(display) ?? display.visibleFrame
        let centre=CGPoint(x:pointer.x+offset.x,y:pointer.y+offset.y)
        let next=CharacterAnchor(at:centre,in:area).frame(in:area,dimensions:placementFrame.size)
        if let bounds=placementBounds {
            let origin=CGPoint(x:next.minX-bounds.minX,y:next.minY-bounds.minY)
            if origin != frame.origin {setFrameOrigin(origin)}
        } else if next != frame {setFrame(next,display:false)}
        if holding {return .moving}
        return .dropped(CharacterAnchor(at:CGPoint(x:next.midX,y:next.midY),in:area,display:CharacterAnchor.displayID(display)))
    }
    func endPlacement() {
        onRegrab=nil
        releasedAt=nil
        ignoresMouseEvents=true
        offset=nil
        outline?.removeFromSuperlayer()
        outline=nil
        if let view=contentView {invalidateCursorRects(for:view)}
    }
    // Only a completed move can extend the session for the two-second hold.
    // The preview lifetime is independent of whether it accepts mouse input.
    func holdPreview(regrab:@escaping ()->Void) {
        let dropped=positioning && offset != nil
        endPlacement()
        releasedAt=ProcessInfo.processInfo.systemUptime
        if dropped {
            onRegrab=regrab
            ignoresMouseEvents=false
        }
    }
    func lockPreview() {
        onRegrab=nil
        ignoresMouseEvents=true
    }
    func exitElapsed(at time:TimeInterval) -> TimeInterval? {
        guard let releasedAt, time>=releasedAt+Self.previewDuration else {return nil}
        return time-(releasedAt+Self.previewDuration)
    }
}
