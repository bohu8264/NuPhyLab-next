import AppKit
import Carbon
import WebKit

// Anya has her own window and preferences. There is no keyboard hook. The
// local view receives placement and gesture coordinates, never key events.
final class KeyBuddyAnya: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    static let baseHeight = 220
    // Screen-space fractions of the full standing figure, including headroom.
    // The mouth is at y=457.3 on the 1440-unit stage at the bite cue (2.08 s).
    private static let mouthFromTop: CGFloat = 0.3176
    private static let tuckOffset: CGFloat = 0.795
    private static let preference = "NuPhyLab.KeyBuddy.Anya"
    private let defaults: UserDefaults
    private let directory: URL
    private var enabled: Bool
    private var anchor: CharacterAnchor?
    private var height: Int
    private var added = false, available = true, hidden = false, english = false
    private var game = false, tucked = false, loaded = false, failed = false
    private var resizing = false
    // A normal press can turn into a double click, never into placement.
    // Keep the original location even if the pointer leaves after mouse-up.
    private struct Touch {
        let point: CGPoint
        let deadline: TimeInterval
        var released = false
    }
    private var pressed: Touch?
    private var panel: CharacterPanel?
    private var web: WKWebView?
    private var observer: NSObjectProtocol?
    private struct DisplayArea: Equatable {
        let id: NSNumber?
        let frame: CGRect
        let visible: CGRect
    }
    private var displayAreas: [DisplayArea] = []
    private func currentAreas() -> [DisplayArea] {
        NSScreen.screens.map {
            DisplayArea(id:$0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                        frame:$0.frame, visible:$0.visibleFrame)
        }
    }
    private var timer: Timer?
    private var lastPointer: CGPoint?
    private var lastCat: CGRect?
    private var slide: (from: CGFloat, start: TimeInterval)?
    private var pending: String?
    private var playing: Bool { enabled && !hidden }
    private var positioning: Bool { panel?.positioning == true }
    private var adjusting: Bool { positioning || resizing || panel?.releasedAt != nil }
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private var actor = CGRect.zero
    var onChange: (Bool) -> Void = { _ in }
    var catFrame: () -> CGRect? = { nil }
    var pointer: () -> CGPoint = { NSEvent.mouseLocation }
    var holding: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }

    var occupiedFrame: CGRect? {
        guard let panel, panel.isVisible else { return catFrame() }
        // The invisible card area must not displace an Easter Egg.
        let visible = game ? panel.frame : actor
        if let cat = catFrame(), cat.insetBy(dx:-24,dy:-24).intersects(visible) {
            return cat.union(visible)
        }
        if let cat = catFrame(), let area = panel.screen?.visibleFrame {
            // The default egg appears at the lower right.
            if cat.contains(CGPoint(x:area.maxX-100,y:area.minY+80)) { return cat }
        }
        return visible
    }

    init(defaults: UserDefaults, directory: URL?) {
        self.defaults = defaults
        self.directory = directory ?? Bundle.main.resourceURL!.appendingPathComponent("ui/dist/anya")
        let saved = defaults.dictionary(forKey:Self.preference)
        enabled = saved?["enabled"] as? Bool ?? false
        anchor = CharacterAnchor(saved:saved)
        let h = saved?["height"] as? Int ?? Self.baseHeight
        height = (110...440).contains(h) ? h : Self.baseHeight
        super.init()
    }

    private func save() {
        var values = anchor?.saved ?? [:]
        values["enabled"] = enabled
        values["height"] = height
        defaults.set(values, forKey:Self.preference)
    }
    func setAdded(_ flag: Bool) {
        if !flag && enabled { enabled = false; hidden = false; save() }
        guard added != flag else { return }
        added = flag
        reconcile()
    }
    func setSessionAvailable(_ flag: Bool) {
        guard available != flag else { return }
        available = flag
        reconcile()
    }

    private func reconcile() {
        guard added, available, playing || adjusting else { shutdown(); return }
        if panel != nil { return }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        if #available(macOS 14.0, *) { config.preferences.inactiveSchedulingPolicy = .none }
        config.userContentController.add(self, name:"anya")
        let frame = CGRect(x:0,y:0,width:CGFloat(height)*0.85,height:CGFloat(height))
        let view = WKWebView(frame:frame,configuration:config)
        view.setValue(false, forKey:"drawsBackground")
        view.underPageBackgroundColor = .clear
        view.navigationDelegate = self
        let window = CharacterPanel(title:"NuPhy Lab · Anya",frame:frame,view:view)
        window.onPress = { [weak self] event in self?.press(event) }
        web = view
        panel = window
        failed = false
        lastCat = catFrame()
        place()
        window.orderFrontRegardless()
        view.loadFileURL(directory.appendingPathComponent("index.html"),allowingReadAccessTo:directory)
        displayAreas = currentAreas()
        observer = NotificationCenter.default.addObserver(forName:NSApplication.didChangeScreenParametersNotification,
            object:nil,queue:.main) { [weak self] _ in self?.refreshDisplays() }
        pace(active:true)
    }

    private func refreshDisplays() {
        // macOS can post a burst of notifications without changing any bounds.
        // Do not clear a held press, a double-click or a partially drawn orbit.
        let areas = currentAreas()
        guard areas != displayAreas else { return }
        let sameScreens = areas.map(\.id) == displayAreas.map(\.id)
            && areas.map(\.frame) == displayAreas.map(\.frame)
        displayAreas = areas
        if sameScreens {
            // A changing Dock only alters usable space. Preserve the current
            // reaction and let the drag keep its original cursor offset.
            if !positioning { place() }
        } else {
            resetInteraction()
        }
    }

    func shutdown() {
        let moving = positioning || panel?.canRegrab == true
        timer?.invalidate(); timer = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        removeFood()
        panel?.endPlacement()
        web?.configuration.userContentController.removeScriptMessageHandler(forName:"anya")
        web?.navigationDelegate = nil
        web?.stopLoading()
        panel?.orderOut(nil)
        panel = nil; web = nil; loaded = false; pending = nil
        pressed = nil; slide = nil; lastPointer = nil
        game = false; tucked = false; resizing = false
        if moving { onChange(false) }
    }

    // No host commands are exposed to the renderer. Only these lifecycle
    // notifications from this bundle's own main document are accepted.
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.webView === web, message.frameInfo.isMainFrame,
              message.frameInfo.request.url?.standardizedFileURL == directory.appendingPathComponent("index.html").standardizedFileURL,
              let event = message.body as? String else { return }
        switch event {
        case "ready":
            loaded = true
            layout()
            if let pending { send(pending); self.pending = nil }
            if positioning { send("drag") }
            onChange(false)
        case "finished":
            if game { game = false; onChange(false) }
        case "failed": loadFailed()
        default: break
        }
    }
    private func loadFailed() {
        failed = true
        shutdown()
        onChange(false)
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if webView === web { loadFailed() }
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === web else { return }
        let retry = loaded
        shutdown()
        if retry { reconcile() } else { loadFailed() }
    }
    private func send(_ op: String, _ values: [CGFloat] = []) {
        guard loaded, let web else {
            if op == "pat" || op == "game" || op == "feed" { pending = op }
            return
        }
        web.callAsyncJavaScript("window.anya(action,values)", arguments:["action":op,"values":values.map{Double($0)}],
                                in:nil,in:.page,completionHandler:nil)
    }

    private func place() {
        guard let panel, let screen = CharacterAnchor.screen(at:pointer(),saved:anchor?.display) else { return }
        let area = screen.visibleFrame
        var f = (anchor ?? CharacterAnchor(x:1,y:1)).frame(in:area,
                            dimensions:CGSize(width:CGFloat(height)*0.85,height:CGFloat(height)))
        if anchor == nil, let cat = catFrame(), cat.intersects(f) {
            let beside = f.offsetBy(dx:cat.minX-f.maxX-6,dy:0)
            if area.contains(beside) { f = beside }
        }
        if tucked { f.origin.y = area.minY }
        actor = f
        // Keep this surface fixed for the lifetime of a desktop interaction.
        // Previously the window moved 186 pt before WebKit could move its
        // canvas back. Only the visible portrait participates in placement.
        if playing {
            if f.midX > area.midX { f.origin.x -= 186 }
            f.size.width += 186
            if f.height < 182 {
                f.origin.y = max(area.minY,min(area.maxY-182,f.midY-91))
                f.size.height = 182
            }
        }
        let top = f.maxY - actor.maxY
        if let start = slide {
            let t = min(1,(now-start.start)/0.44)
            f.origin.y = start.from + (f.minY-start.from)*(1-pow(1-t,3))
            if t >= 1 { slide = nil }
            actor.origin.y = f.maxY - top - actor.height
        }
        if panel.frame != f { panel.setFrame(f,display:true) }
        panel.placementBounds = playing ? actor.offsetBy(dx:-panel.frame.minX,dy:-panel.frame.minY) : nil
        layout()
    }
    private func layout() {
        guard let panel else { return }
        let area = panel.screen?.visibleFrame ?? panel.frame
        let f = panel.frame
        let right = actor.midX > area.midX
        send("layout",[actor.midX-f.minX,f.maxY-actor.maxY,actor.height,
                       right ? 1:0,Self.tuckOffset,tucked ? 1:0,english ? 1:0])
    }
    private func tuck(_ value: Bool) {
        guard let panel, tucked != value else { return }
        tucked = value
        if !reduced { slide = (panel.frame.minY, now) }
        place()
        send(value ? "tuck":"wake")
        pace(active:true)
        onChange(false)
    }
    private func clearAction() {
        removeFood()
        pressed = nil; pending = nil; game = false
    }
    private func resetInteraction(replacing: Bool = false) {
        let moving = positioning || panel?.canRegrab == true
        if !playing { shutdown(); return }
        clearAction()
        slide = nil
        tucked = false; resizing = false
        panel?.endPlacement()
        panel?.alphaValue = 1
        if !replacing { send("reset") }
        place()
        if moving { onChange(false) }
    }
    private func press(_ event: NSEvent) {
        guard let panel, playing, !adjusting, !IsSecureEventInputEnabled() else { return }
        let p = event.locationInWindow
        let global = panel.convertPoint(toScreen:p)
        if game && !actor.contains(global) {
            send("pick",[p.x,panel.frame.height-p.y])
            return
        }
        if game || food != nil { resetInteraction(); onChange(false) }
        if tucked { tuck(false); return }
        if event.clickCount == 2 {
            pressed = nil
            tuck(true)
            return
        }
        pressed = Touch(point:global,deadline:now + NSEvent.doubleClickInterval)
        send("touch",[(global.x-actor.midX)/actor.height,(actor.maxY-global.y)/actor.height])
        pace(active:true)
    }
    private func adjust(_ operation: String) {
        guard available, !positioning, !IsSecureEventInputEnabled() else { return }
        if playing { resetInteraction() }
        resizing = true
        panel?.endPlacement()
        reconcile()
        panel?.alphaValue = 1
        place()
        if operation == "move" {
            resizing = false
            panel?.beginPlacement()
            send("drag")
        }
        pace(active:true)
    }
    private func release() {
        resizing = false
        guard let panel else { return }
        if playing && !positioning {
            panel.endPlacement()
        } else {
            panel.holdPreview { [weak self] in
                self?.panel?.alphaValue = 1
                self?.send("drag")
                self?.pace(active:true)
                self?.onChange(false)
            }
        }
    }

    // A second small, click-through panel carries only the peanut. Even while
    // throwing across displays the actor never needs a screen-sized web view.
    private final class PeanutView: NSView {
        let art: NSImage
        var angle: CGFloat = 0, diameter: CGFloat = 48
        init(art: NSImage) {
            self.art = art
            super.init(frame:CGRect(x:0,y:0,width:70,height:70))
        }
        required init?(coder:NSCoder) { nil }
        override func draw(_ dirtyRect:NSRect) {
            guard let context = NSGraphicsContext.current else { return }
            context.saveGraphicsState()
            defer { context.restoreGraphicsState() }
            context.cgContext.translateBy(x:bounds.midX,y:bounds.midY)
            context.cgContext.rotate(by:angle)
            context.imageInterpolation = .high
            art.draw(in:CGRect(x:-diameter/2,y:-diameter/2,width:diameter,height:diameter))
        }
    }
    private final class Peanut {
        let panel: CharacterPanel
        let image: PeanutView
        var start: CGPoint
        var launch: TimeInterval?
        var releasing: TimeInterval?
        var handingOff = false
        var releaseAngle: CGFloat = 0
        var dragged = false, close = false, reached = false
        init(image art:NSImage, point:CGPoint) {
            image = PeanutView(art:art)
            panel = CharacterPanel(title:"NuPhy Lab · Peanut",frame:image.bounds,view:image)
            start = point
        }
        func move(_ p: CGPoint, angle: CGFloat, diameter: CGFloat) {
            panel.setFrameOrigin(CGPoint(x:p.x-image.bounds.midX,y:p.y-image.bounds.midY))
            image.angle = angle
            image.diameter = diameter
            image.needsDisplay = true
            if !panel.isVisible { panel.orderFrontRegardless() }
        }
    }
    private var food: Peanut?
    private func removeFood() {
        food?.panel.orderOut(nil)
        food = nil
    }
    private func feed(drag: Bool) {
        guard let image = NSImage(contentsOf:directory.appendingPathComponent("peanut.svg")) else {return}
        let nut = Peanut(image:image,point:pointer())
        food = nut
        if !drag { nut.launch = now }
        send("feed")
        pace(active:true)
    }
    private func advanceFood(_ nut: Peanut, pointer p:CGPoint, at time:TimeInterval, down:Bool) {
        if nut.handingOff { return }
        if let start = nut.releasing {
            let t = min(1,(time-start)/0.2)
            nut.panel.alphaValue = 1-t*t*(3-2*t)
            if t>=1 { removeFood() }
            return
        }
        let h = actor.height
        let mouth = CGPoint(x:actor.midX,y:actor.maxY-h*Self.mouthFromTop)
        let distance = hypot(p.x-mouth.x,p.y-mouth.y)/h
        if nut.launch == nil {
            if hypot(p.x-nut.start.x,p.y-nut.start.y)>5 { nut.dragged = true }
            if distance<0.34 { nut.close = true; nut.reached = true }
            else if distance>0.49 { nut.close = false }
            if down {
                nut.releaseAngle = reduced ? 0 : min(0.55,max(-0.55,(p.x-actor.midX)*0.0028))
                nut.move(p,angle:nut.releaseAngle,diameter:44)
                send("follow",[(p.x-mouth.x)/h,(mouth.y-p.y)/h,nut.close ? 1:0])
                return
            }
            if nut.dragged && distance>0.40 {
                nut.releasing = time
                send("miss",[nut.reached ? 1:0]);return
            }
            if nut.dragged { nut.start = p }
            nut.launch = time
        }
        guard let launch = nut.launch else { return }
        let u = min(1,(time-launch)/(reduced ? 0.16 : nut.dragged ? 0.36 : 0.96))
        let end = mouth
        let v = 1-pow(1-u,1.45)
        let headroom = (panel?.screen?.visibleFrame.maxY ?? actor.maxY)-max(nut.start.y,end.y)
        let jump = min(nut.dragged ? 28 : h*0.72,max(0,headroom-20))*4*u*(1-v)
        let point = CGPoint(x:nut.start.x+(end.x-nut.start.x)*v, y:nut.start.y+(end.y-nut.start.y)*v+jump)
        let near = min(1,max(0,(u-0.64)/0.36))
        let settle = near*near*(3-2*near)
        let landing = h*0.064
        let size = nut.dragged ? 44 : 48*min(1,h/190)
        if !reduced {
            let angle = nut.dragged ? nut.releaseAngle*(1-v)+0.24*sin(u * .pi) : 2 * .pi * v
            nut.move(point,angle:angle,diameter:size+(landing-size)*settle)
        }
        if u<1 {
            send("follow",[(point.x-end.x)/h,(end.y-point.y)/h,u>0.26 || nut.close ? 1:0])
            return
        }
        // Hand off a full bite to the portrait. Keep the flight window until
        // WebKit paints the same artwork at this exact location and scale.
        guard let web else { removeFood(); return }
        nut.handingOff = true
        let finish = { [weak self,weak nut] in
            guard let self, let nut, self.food === nut else { return }
            self.removeFood()
        }
        let pose = [Double(landing/h),Double((actor.maxY-end.y)/h)]
        web.callAsyncJavaScript("return window.anya('eat',pose)",arguments:["pose":pose],in:nil,in:.page) { _ in finish() }
        // A suspended render process must not strand a floating panel.
        DispatchQueue.main.asyncAfter(deadline:.now()+0.28,execute:finish)
    }

    private func pace(active: Bool) {
        let interval = active ? 1.0/60 : 1.0/24
        guard timer?.timeInterval != interval else { return }
        timer?.invalidate()
        let clock = Timer(timeInterval:interval,repeats:true) { [weak self] _ in self?.tick() }
        clock.tolerance = active ? 0.001:0.006
        RunLoop.main.add(clock,forMode:.common)
        timer = clock
    }
    // Keep the space below the hands and between the shoes click-through.
    // The pose moves a little on press, so the silhouette allows a small margin.
    static func hitFigure(x:CGFloat, y:CGFloat, tucked:Bool) -> Bool {
        let dx=abs(x), dy=y-(tucked ? tuckOffset : 0)
        switch dy {
        case 0.077..<0.126: return dx<0.042
        case 0.126..<0.160: return dx<0.095
        case 0.160..<0.30: return dx<0.143
        case 0.30..<0.394: return dx<0.156
        case 0.394..<0.47: return dx<0.191
        case 0.47..<0.56: return dx<0.112 || abs(dx-(0.171-(dy-0.47)*0.82))<0.036
        case 0.56..<0.76: return dx<0.114+(dy-0.56)*0.24
        case 0.76..<0.98: return abs(dx-0.079)<0.033
        default: return false
        }
    }
    private func tick() {
        guard let panel else { return }
        if IsSecureEventInputEnabled() {
            if adjusting || pressed != nil || food != nil || game {resetInteraction()}
            panel.ignoresMouseEvents = true
            lastPointer = nil
            return
        }
        let p = pointer(), time = now, down = holding()
        if let touch = pressed {
            let start = touch.point
            if !touch.released && down && hypot(p.x-start.x,p.y-start.y) >= 5 {
                // A swipe while locked cancels the tap. Never move the panel
                // or play a second reaction when the user lets go.
                pressed = nil
                send("reset")
            } else if touch.released || !down {
                pressed?.released = true
                if time >= touch.deadline {
                    pressed = nil
                    send("pat",[(start.x-actor.midX)/actor.height,(actor.maxY-start.y)/actor.height])
                }
            }
        }
        panel.trackPlacementHit(p)
        if positioning {
            let previous = panel.frame
            let result = panel.movePlacement(pointer:p,holding:down)
            if previous != panel.frame {
                actor = panel.placementFrame
                send("dragLook",[panel.frame.midX-previous.midX])
            }
            switch result {
            case .moving: break
            case .cancelled: resetInteraction()
            case .dropped(let target):
                anchor = target
                save(); release(); place(); send("drop"); onChange(true)
            }
            return
        }
        if resizing && !down { release() }
        if let elapsed = panel.exitElapsed(at:time) {
            if panel.canRegrab {
                panel.lockPreview()
                onChange(false)
            }
            if playing { panel.endPlacement() }
            else {
                if elapsed >= 0.42 { shutdown();return }
                let u = elapsed/0.42
                panel.alphaValue = 1-u*u*(3-2*u)
            }
        }
        if !adjusting && pressed == nil {
            let cat = catFrame()
            if slide != nil || (anchor == nil && lastCat != cat && !game && food == nil) {
                lastCat = cat
                place()
            }
        }
        let local = panel.convertPoint(fromScreen:p)
        let y = panel.frame.height-local.y
        let dx = (p.x-actor.midX)/actor.height
        let dy = (actor.maxY-p.y)/actor.height
        let hit = Self.hitFigure(x:dx,y:dy,tucked:tucked)
        let cards = game && (p.x < actor.minX || p.x >= actor.maxX) && abs(local.y-panel.frame.height/2)<81
        let active = panel.frame.contains(p) && (hit || cards)
        if playing && !adjusting {
            let ignore = !active && pressed?.released != false
            if panel.ignoresMouseEvents != ignore { panel.ignoresMouseEvents = ignore }
        }
        let near = actor.insetBy(dx:-actor.height*1.7,dy:-actor.height*1.7).contains(p) || cards
        let tracking = near && p != lastPointer && !tucked && playing && !down
        if let food, loaded {
            advanceFood(food,pointer:p,at:time,down:down)
        } else if loaded && playing && !adjusting && !tucked && pressed == nil {
            if tracking { send("glance",[local.x,y,CGFloat(time * 1000)]) }
            else if (!near || down) && lastPointer != nil { send("leave") }
            lastPointer = near && !down ? p:nil
        }
        pace(active:adjusting || slide != nil || pressed != nil || food != nil || tracking)
    }

    func command(_ body: [String:Any]) -> [String:Any] {
        let op = body["op"] as? String ?? "status"
        english = body["language"] as? String == "en"
        if !added || (positioning && !["enable","cancel","dismiss"].contains(op)) { return status }
        switch op {
        case "enable":
            if let value = body["value"] as? Bool {
                enabled = value; hidden = false; save()
                if value { resetInteraction();reconcile() } else { shutdown() }
            }
        case "visibility":
            if enabled {
                hidden.toggle()
                if hidden { shutdown() } else { reconcile() }
            }
        case "size":
            if let h = body["value"] as? Int, (110...440).contains(h) {
                height = h; save(); adjust(op)
            }
        case "sizeStart","move": adjust(op)
        case "preview":
            adjust(op)
            send("pat")
        case "reset":
            height = Self.baseHeight; anchor = nil; save(); adjust(op)
        case "cancel": resetInteraction()
        case "pat","feed","game":
            guard available, playing, !IsSecureEventInputEnabled() else { break }
            let close = game && op == "game"
            if adjusting || tucked || slide != nil || panel == nil {
                resetInteraction(replacing:!close)
                reconcile()
            } else {
                // Leave the current surface and anchor alone, even when the
                // settings window is on another display. Blend from this pose.
                clearAction()
                if close { send("reset") }
            }
            guard !close else { break }
            if op == "game" { game = true; send("game",[english ? 1:0]) }
            else if op == "feed" { feed(drag:body["value"] as? Bool == true) }
            else { send("pat") }
        case "dismiss":
            if adjusting || game || food != nil { resetInteraction() }
        default: break
        }
        return status
    }
    private var status: [String:Any] {
        ["enabled":enabled,"visible":playing && panel != nil,"height":height,
         "custom":anchor != nil,"positioning":positioning,"placed":panel?.canRegrab == true,"game":game,
         "tucked":tucked,"failed":failed]
    }
}
