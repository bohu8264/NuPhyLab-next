// Compile in the same file as EggOne.swift to exercise private callbacks without
// event injection or installing a global listener. This runs in an isolated process.
import WebKit
private extension EggOneClock {
    // The clock is created immediately before installing the first keyframes.
    // Creating / ordering the full-screen window can itself take several frames.
    var startOfFirstRise:TimeInterval {previous-phase}
}
private final class EggBridge: NSObject,WKScriptMessageHandlerWithReply {
    let egg: EggOne
    let origin: URL
    let sidebar: URL
    var buddy:KeyBuddy?
    var simulatePermission=false
    init(_ egg:EggOne,_ origin:URL,_ sidebar:URL) { self.egg=egg; self.origin=origin; self.sidebar=sidebar }
    func sync() {
        let ids = (try? JSONDecoder().decode([String].self,from:Data(contentsOf:sidebar))) ?? []
        egg.setAdded(ids.contains("egg-one"))
    }
    func userContentController(_ userContentController:WKUserContentController,didReceive message:WKScriptMessage,
                               replyHandler:@escaping (Any?,String?)->Void) {
        guard message.frameInfo.isMainFrame, let url = message.frameInfo.request.url,
              url.host==origin.host,url.port==origin.port,url.scheme==origin.scheme,
              let body = message.body as? [String:Any] else {replyHandler(nil,"Invalid origin");return}
        sync()
        if message.name=="keyBuddy", let buddy {
            // Exercise the real overlays using an isolated defaults suite and
            // disabled input access. Never prompt for a photo or permissions.
            guard let op=body["op"] as? String,
                  ["enable","visibility","catalog","dismiss","move","drag","cancel","size","sizeStart","reset","status","feed","game","pat","preview"].contains(op)
                else {replyHandler(nil,"Not permitted in this fixture");return}
            buddy.handle(body) { value,error in
                guard var result=value as? [String:Any] else {replyHandler(value,error);return}
                NSApp.windows.first(where:{$0.title=="NuPhy Lab · Key Buddy" && $0.isVisible})?.alphaValue=0.002
                NSApp.windows.first(where:{$0.title=="NuPhy Lab · Anya" && $0.isVisible})?.alphaValue=0.002
                result["permission"]=true
                replyHandler(result,error)
            }
            return
        }
        var response=egg.command(body)
        if simulatePermission {response["permission"]=true;response["listening"]=true}
        // Keep the real test window unobtrusive on the developer's desktop.
        egg.dimTestOverlay()
        replyHandler(response,nil)
    }
}
@main struct CheckEggOne {
    @MainActor static func main() { EggOne.runChecks() }
}
extension EggOne {
    fileprivate var riseStart:TimeInterval? {clock?.startOfFirstRise}
    fileprivate func dimTestOverlay() { panel?.alphaValue=0.002 }
    @MainActor static func runChecks(){
        let app=NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {try await check();exit(0)} catch {print("Error",error);exit(3)}
        }
        app.run()
    }
    @MainActor static func check() async throws {
        // These deliberately invisible panels still need the display timer to
        // run while we measure the 2 s hold and catch the short exit animation.
        let activity=ProcessInfo.processInfo.beginActivity(options:[.userInitiated,.latencyCritical],reason:"Measure desktop preview timing")
        defer {ProcessInfo.processInfo.endActivity(activity)}
        let a = CommandLine.arguments
        let origin=URL(string:a[1])!
        precondition(origin.host=="127.0.0.1")
        let suite="NuPhyLab.QA."+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        var blocked=false
        let art=URL(fileURLWithPath:a[2])
        let egg=EggOne(defaults:defaults,directory:art,allowed:{false},secure:{blocked})
        var pointer=NSEvent.mouseLocation, down=false
        egg.pointer={pointer}
        egg.holding={down}
        defer { egg.shutdown() }
        let bridge=EggBridge(egg,origin,URL(fileURLWithPath:a[3]))
        let profile=#"{"active":"tuxedo","custom":{"coat":"slate","eyes":"amber","eyeShape":"standard","ears":"rounded","face":"round","pattern":"solid","marking":"ivory"}}"#
        defaults.set(Data(profile.utf8),forKey:"NuPhyLab.KeyBuddyCats")
        let layout=URL(fileURLWithPath:a[7])
        let buddy=KeyBuddy(defaults:defaults,layoutURL:layout,anyaDirectory:art.deletingLastPathComponent().appendingPathComponent("anya"),allowed:{false})
        buddy.pointer={pointer}
        buddy.holding={down}
        buddy.setAdded(true)
        bridge.buddy=buddy
        defer {buddy.shutdown()}
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.inactiveSchedulingPolicy = .none
        config.userContentController.addScriptMessageHandler(bridge,contentWorld:.page,name:"eggOne")
        config.userContentController.addScriptMessageHandler(bridge,contentWorld:.page,name:"keyBuddy")
        let frame=CGRect(x:0,y:0,width:Double(a[4])!,height:Double(a[5])!)
        let web=WKWebView(frame:frame,configuration:config)
        buddy.onChange={ [weak web] placed in
            web?.evaluateJavaScript("window.dispatchEvent(new CustomEvent('nuphylab:buddy-change',{detail:\(placed)}))",completionHandler:nil)
        }
        buddy.anya.onChange={ [weak web] placed in
            web?.evaluateJavaScript("window.dispatchEvent(new CustomEvent('nuphylab:anya-change',{detail:\(placed)}))",completionHandler:nil)
        }
        egg.onChange={ [weak web] placed in
            web?.evaluateJavaScript("window.dispatchEvent(new CustomEvent('nuphylab:egg-change',{detail:\(placed)}))",completionHandler:nil)
        }
        let host=NSPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        host.isReleasedWhenClosed=false
        host.ignoresMouseEvents=true
        host.contentView=web
        host.hidesOnDeactivate=false
        host.center()
        host.alphaValue=0.002
        host.orderFrontRegardless()
        defer {host.orderOut(nil)}
        func waitFor(_ condition:String) async throws {
            for _ in 0..<85 {
                if (try? await web.evaluateJavaScript("Boolean("+condition+")") as? Bool) == true {return}
                try await Task.sleep(nanoseconds:80_000_000)
            }
            print("Timed out",condition,(try? await web.evaluateJavaScript("document.body.innerText.slice(0,350)")) ?? "")
            exit(4)
        }
        func click(_ selector:String) async throws {
            try await waitFor("document.querySelector('\(selector)')?.offsetWidth>0")
            _=try await web.evaluateJavaScript("document.querySelector('\(selector)').click()")
        }
        let output=URL(fileURLWithPath:a[6])
        func save(_ image:NSImage,_ name:String) throws {
            let bitmap = NSBitmapImageRep(data:image.tiffRepresentation!)!
            try bitmap.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent(name+".png"))
        }
        func require(_ b:Bool,_ name:String) {
            if !b {print("FAILED",name);exit(6)}
            print("PASS",name)
        }
        func slide(_ kind:String,_ percent:Int) async throws {
            _=try await web.evaluateJavaScript("""
            (()=>{const range=document.querySelector('.\(kind)-size input');
              Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(range,'\(percent)');
              range.dispatchEvent(new Event('input',{bubbles:true}));return true})()
            """)
            try await waitFor("document.querySelector('.\(kind)-size output').textContent==='\(percent)%'")
            try await Task.sleep(nanoseconds:70_000_000)
        }
        func pause(until time:TimeInterval) async throws {
            let left=time-ProcessInfo.processInfo.systemUptime
            if left>0 {try await Task.sleep(nanoseconds:UInt64(left*1e9))}
        }
        // A fresh profile should neither open a panel nor install a tap.
        egg.setAdded(false)
        require(defaults.object(forKey:egg.preference)==nil && egg.localMonitor==nil,"initial sidebar sync keeps first-use defaults")
        require(egg.command(["op":"enable","value":true])["visible"] as? Bool == false && egg.tap==nil,"removed feature is inert")
        web.load(URLRequest(url:origin))
        try await waitFor("document.querySelector('.app-shell')")
        try await Task.sleep(nanoseconds:400_000_000)
        try await waitFor("document.querySelector('.settings-overlay-v6')")
        _=try await web.evaluateJavaScript("Array.from(document.querySelectorAll('.modal-shade button')).find(b=>['稍后','Later'].includes(b.textContent.trim())).click()")
        try await waitFor("!document.querySelector('.settings-overlay-v6')")
        _=try await web.evaluateJavaScript("Array.from(document.querySelectorAll('.startup-notice button')).find(b=>['关闭提示','Dismiss'].includes(b.innerText.trim()))?.click()")
        try await waitFor("!document.querySelector('.startup-notice,.settings-overlay-v6')")
        try await click(".sidebar-bottom nav button")
        let chinese = a[4]=="1080"
        let title = chinese ? "彩蛋" : "Easter Eggs"
        let label = chinese ? "彩蛋一" : "Easter Egg 1"
        try await waitFor("document.querySelector('[data-feature=egg-one] h3')?.textContent==='\(title)'")
        require(try await web.evaluateJavaScript("!(/阿尼亚|Anya|[123]|右下角|bottom right/i.test(document.querySelector('[data-feature=egg-one]').innerText))") as? Bool == true,"feature card does not spoil the surprise")
        let outlines="""
        Array.from(document.querySelectorAll('svg.lab-symbol')).every(icon=>
          Array.from(icon.querySelectorAll('rect,path,ellipse,circle')).every(shape=>{
            const s=getComputedStyle(shape);
            return s.fill==='none' && s.stroke!=='none' && s.stroke===s.color;
          }))
        """
        require(try await web.evaluateJavaScript("document.querySelectorAll('.feature-card .lab-symbol').length>=20 && "+outlines) as? Bool == true,"every feature and sidebar symbol uses visible outlines")
        try await Task.sleep(nanoseconds:180_000_000)
        try save(try await web.takeSnapshot(configuration:nil),"features-"+a[4])
        try await click("[data-feature=egg-one] .feature-add")
        try await waitFor("document.querySelector('[data-feature=egg-one] .feature-remove:not(:disabled)')")
        try await click("[data-feature=egg-one] button:not(.feature-remove)")
        try await waitFor("document.querySelector('.egg-one [role=switch]:not(:disabled)')?.ariaChecked==='true'")
        require(try await web.evaluateJavaScript("document.querySelector('.lab-page-header h1').innerText==='\(title)' && document.querySelector('.sidebar .active').innerText.trim()==='\(title)' && document.querySelector('.egg-one').innerText.trim()==='\(label)' && !document.querySelector('.egg-one img,.egg-one kbd,.egg-one button:not([role=switch])')") as? Bool == true,"only the named switch is visible")
        require(egg.tap==nil && egg.panel==nil && egg.command(["op":"preview"])["visible"] as? Bool == false,"opening and obsolete preview are inert")
        try await Task.sleep(nanoseconds:250_000_000)
        try save(try await web.takeSnapshot(configuration:nil),"page-"+a[4])
        require(try await web.evaluateJavaScript("document.querySelector('.egg-option').offsetWidth<210 && document.querySelector('.egg-option [role=switch]').offsetWidth<=36") as? Bool == true,"compact row and smaller switch")
        require(egg.command(["op":"size","size":448])["size"]==nil && egg.anchor==EggAnchor() && egg.size==224,"locked settings cannot be accessed")
        require(egg.command(["op":"select","value":"shock"])["expression"]==nil && egg.expression == .cheer,"locked page does not expose or select stickers")
        require(egg.command(["op":"mode","value":"random"])["mode"]==nil && egg.mode == .fixed && egg.upcoming==nil,"no shuffle or prefetch before reveal")
        require(try await web.evaluateJavaScript(outlines) as? Bool == true,"active icon stays outlined")
        require(egg.enabled && egg.localMonitor != nil && !egg.revealed,"first add is enabled without disclosing the surprise")
        try await click(".egg-one [role=switch]")
        try await waitFor("document.querySelector('.egg-option [aria-checked=false]:not(:disabled)')")
        egg.pressed()
        let off=EggOne(defaults:defaults,directory:art,allowed:{false},secure:{false})
        off.setAdded(true)
        require(!off.enabled && off.localMonitor==nil && egg.localMonitor==nil && egg.panel==nil,"off blocks triggers and survives relaunch")
        off.shutdown()
        try await click(".egg-one [role=switch]")
        try await waitFor("document.querySelector('.egg-option [aria-checked=true]:not(:disabled)')")
        require(egg.panel==nil && !egg.revealed && egg.localMonitor != nil,"enabling does not play or unlock")
        NSApp.sendEvent(NSEvent(cgEvent:key(18,true,.maskCommand))!)
        NSApp.sendEvent(NSEvent(cgEvent:key(21))!)
        require(egg.panel==nil,"a shortcut and the 4 key leave the surprise hidden")
        NSApp.sendEvent(NSEvent(cgEvent:key(chinese ? 18 : 85,true,chinese ? [] : .maskNumericPad))!)
        egg.dimTestOverlay()
        guard let panel=egg.panel,let view=panel.contentView as? EggView else {print("No panel after local key");exit(5)}
        require(egg.enabled && egg.tap==nil && panel.isVisible && !defaults.bool(forKey:egg.unlockedKey),"a local key starts the premiere without writing the reveal")
        require(panel.ignoresMouseEvents && !panel.canBecomeKey && !panel.canBecomeMain && !panel.isKeyWindow && !panel.isOpaque,"transparent click-through non-activating panel")
        let area=panel.screen!.visibleFrame
        let display=panel.screen!.frame
        require(panel.frame==display && egg.premiere,"first playback fills current display")
        require(egg.command(["op":"select","value":"dizzy"])["expression"]==nil && egg.panel===panel && egg.expression == .cheer,"first reveal cannot be replaced or spoiled")
        require(try await web.evaluateJavaScript("!document.querySelector('.egg-details,.egg-access,.egg-hint,.egg-one img') && document.querySelector('.egg-one').innerText.trim()==='\(label)'") as? Bool == true,"no spoilers until the first animation finishes")
        for _ in 1...6 {egg.pressed()}
        require(egg.panel===panel && panel.frame==display && egg.clock?.beat(at:ProcessInfo.processInfo.systemUptime)==nil,"key burst does not extend reveal")
        let track=view.layer!.sublayers![0]
        let group = track.animation(forKey:"play") as! CAAnimationGroup
        let positions=(group.animations![0] as! CAKeyframeAnimation).values as! [NSValue]
        let samples=positions[2...30].map{$0.pointValue.y}
        require(zip(samples,samples.dropFirst()).allSatisfy{$0 < $1},"no plateau across the first half second of display keyframes")
        let reduced=view.art.poses(at:0.2,reduced:true)
        require(reduced[0].point==view.art.poses(at:1.1,reduced:true)[0].point && reduced.dropFirst(4).allSatisfy{$0.opacity==0},"reduce motion is a stationary fade")
        func capturePanel(_ content:NSView,_ name:String) throws {
            guard let tree=content.layer?.presentation() else {print("Missing layer tree");exit(5)}
            let scale=min(2,1000/content.bounds.width)
            let ctx=CGContext(data:nil,width:Int(content.bounds.width*scale),height:Int(content.bounds.height*scale),bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.scaleBy(x:scale,y:scale)
            tree.render(in:ctx)
            let image=ctx.makeImage()!
            let rep=NSBitmapImageRep(cgImage:image)
            try rep.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent(name+"-"+a[4]+".png"))
        }
        // UI polling may finish a few display frames after playback starts.
        // Anchor the observation to playback so the intentional rebound after
        // the first peak is never counted as a reversal on the way up.
        let sampleStart=egg.riseStart!
        let initialDelay=ProcessInfo.processInfo.systemUptime-sampleStart
        var samplesY=[Double]()
        while ProcessInfo.processInfo.systemUptime-sampleStart < 0.5 {
            if let presentation=track.presentation(),presentation.opacity>0 {
                samplesY.append(presentation.position.y)
            }
            try await Task.sleep(nanoseconds:9_000_000)
        }
        let unique=Set(samplesY.map {Int($0.rounded())}).count
        print("RISE",unique,"positions in",samplesY.count,"presentation samples, start delay ms",Int(initialDelay*1000))
        print("SAMPLES",samplesY.map{Int($0.rounded())})
        require(unique>4 && zip(samplesY,samplesY.dropFirst()).allSatisfy{$0<=$1+0.5},"real layer moves forward on the rise")
        try await Task.sleep(nanoseconds:380_000_000)
        try capturePanel(view,"reveal")
        bridge.simulatePermission=true
        try await waitFor("document.querySelector('.egg-thumb img')?.naturalWidth>0 && !document.querySelector('.egg-access')")
        require(egg.panel==nil && egg.timer==nil && egg.clock==nil && defaults.bool(forKey:egg.unlockedKey),"animation ends and unlocks settings without a reload")
        try await Task.sleep(nanoseconds:250_000_000)
        try save(try await web.takeSnapshot(configuration:nil),"settings-"+a[4])
        require(try await web.evaluateJavaScript("""
          (()=>{const card=document.querySelector('.egg-card');
            const thumbs=[...card.querySelectorAll('.egg-choices button')];
            return card.scrollWidth<=card.clientWidth && card.offsetWidth<=415 && card.offsetHeight<=360 &&
              document.querySelectorAll('.egg-choices img').length===10 &&
              new Set(thumbs.map(el=>el.offsetTop)).size===2 &&
              thumbs.every(el=>el.scrollWidth<=el.clientWidth && el.querySelector('span').offsetHeight<=17) &&
              card.querySelector('[data-mode=fixed]').ariaPressed==='true' &&
              card.querySelector('[data-mode=random]').ariaPressed==='false' &&
              [...document.querySelectorAll('.egg-choices img')].every(img=>img.naturalHeight===168) &&
              document.querySelectorAll('.egg-choices [aria-pressed=true]').length===1 &&
              document.querySelector('.egg-size input').value==='100' && document.querySelectorAll('.egg-hint kbd').length===3 &&
              !document.querySelector('.egg-grid,.egg-screen,.egg-demo') && document.querySelector('.egg-reset').disabled;
          })()
        """) as? Bool == true,"ten stickers in two rows, two modes and a single fixed selection in one compact card")
        egg.pressed()
        let corner=egg.panel!.frame
        require(corner.size==CGSize(width:224,height:224) && abs(corner.minY-area.minY)<1 && abs(corner.maxX-area.maxX)<1 && !egg.premiere,"second trigger is the smaller bottom-right edition")
        try await click(".egg-one [role=switch]")
        try await waitFor("document.querySelector('.egg-option [aria-checked=false]')")
        require(!egg.enabled && egg.panel==nil && egg.timer==nil,"switch off clears animation")
        try await click("[data-expression=sleep]")
        try await waitFor("document.querySelector('.egg-thumb')?.dataset.expression==='sleep'")
        require(egg.expression == .sleep && egg.art==nil && egg.panel==nil && egg.tap==nil,"choose while off without starting a listener or animation")
        _=egg.command(["op":"sizeStart"])
        egg.dimTestOverlay()
        print("Locked size preview",egg.panel?.frame as Any,"expected",corner,"enabled",egg.enabled,"added",egg.added,"available",egg.available,"canPlay",egg.canPlay(),"tap",egg.tap != nil,"asset",egg.art != nil)
        require(egg.panel?.frame==corner && egg.tap==nil && !egg.enabled,"slider can preview a revealed sticker without enabling it")
        egg.dismiss()
        try await click(".egg-one [role=switch]")
        try await waitFor("document.querySelector('.egg-option [aria-checked=true]')")
        require(egg.panel==nil && egg.revealed,"turning on again neither replays nor resets the reveal")
        try await click(".egg-preview")
        try await waitFor("document.querySelector('.egg-preview:not(:disabled)')")
        require(egg.panel?.frame==corner && !egg.premiere && (egg.panel?.contentView as? EggView)?.art.expression == .sleep,"preview uses the persisted choice")
        try await click(".egg-position")
        try await waitFor("document.querySelector('.egg-position').ariaPressed==='true'")
        require(egg.positioning && egg.panel?.ignoresMouseEvents==false && egg.panel?.frame==corner,"placement makes only the sticker draggable")
        require(egg.command(["op":"select","value":"shock"])["expression"] as? String=="sleep" && egg.positioning,"changing sticker during placement is rejected")
        require(egg.command(["op":"mode","value":"random"])["mode"] as? String=="fixed" && egg.positioning,"shuffle cannot interrupt placement")
        let overlay=egg.panel!
        let start=CGPoint(x:corner.width/2+13,y:corner.height/2-9)
        pointer=CGPoint(x:corner.minX+start.x,y:corner.minY+start.y)
        down=true
        let grab=NSEvent.mouseEvent(with:.leftMouseDown,location:start,modifierFlags:[],timestamp:0,
            windowNumber:overlay.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
        overlay.sendEvent(grab)
        egg.tick()
        require(overlay.frame==corner,"off-centre grab does not jump")
        pointer=CGPoint(x:area.minX+area.width*0.32,y:area.minY+area.height*0.61)
        egg.tick()
        require(abs(overlay.frame.midX-pointer.x+13)<1 && abs(overlay.frame.midY-pointer.y-9)<1 && defaults.dictionary(forKey:egg.placementKey)==nil,"free drag preserves grab offset and waits for release")
        require(try await web.evaluateJavaScript("!document.body.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true,cancelable:true}))") as? Bool == true,"Escape is handled during placement")
        try await waitFor("document.querySelector('.egg-position').ariaPressed==='false'")
        require(egg.panel==nil && egg.anchor==EggAnchor() && defaults.dictionary(forKey:egg.placementKey)==nil,"Escape cancels without saving")
        down=false
        overlay.sendEvent(NSEvent.mouseEvent(with:.leftMouseUp,location:start,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
            windowNumber:overlay.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:0)!)
        // Send events to the isolated host only. Do not post system-wide mouse events.
        var xy=try await web.evaluateJavaScript("(()=>{const r=document.querySelector('.egg-thumb').getBoundingClientRect();return [r.left+r.width/2,r.top+r.height/2]})()") as! [Double]
        var sequence=2
        func mouse(_ type:NSEvent.EventType, _ x:Double) {
           if type == .leftMouseDown {sequence+=1}
           let point=CGPoint(x:xy[0]+x,y:frame.height-xy[1])
           let event=NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:host.windowNumber,context:nil,eventNumber:sequence,clickCount:1,pressure:type == .leftMouseUp ? 0:1)!
           host.sendEvent(event)
        }
        func dragThumbnail(_ distance:Double) async throws {
            down=true
            mouse(.leftMouseDown,0)
            try await Task.sleep(nanoseconds:85_000_000)
            mouse(.leftMouseDragged,15)
            try await Task.sleep(nanoseconds:85_000_000)
            mouse(.leftMouseDragged,distance)
            try await Task.sleep(nanoseconds:100_000_000)
            mouse(.leftMouseUp,distance)
            down=false
            try await Task.sleep(nanoseconds:110_000_000)
        }
        func grabCentre(_ win:CharacterPanel, to target:CGPoint) async throws {
            let origin=win.placementFrame
            pointer=CGPoint(x:origin.midX,y:origin.midY)
            for _ in 0..<15 where win.ignoresMouseEvents {try await Task.sleep(nanoseconds:16_000_000)}
            require(win.positioning && !win.ignoresMouseEvents,"button arms a stationary desktop panel")
            down=true
            sequence+=1
            win.sendEvent(NSEvent.mouseEvent(with:.leftMouseDown,location:win.convertPoint(fromScreen:pointer),
                modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:win.windowNumber,
                context:nil,eventNumber:sequence,clickCount:1,pressure:1)!)
            pointer=target
            for _ in 0..<35 {
                if abs(win.placementFrame.midX-target.x)<1 && abs(win.placementFrame.midY-target.y)<1 {break}
                try await Task.sleep(nanoseconds:16_000_000)
            }
            require(abs(win.placementFrame.midX-target.x)<1 && abs(win.placementFrame.midY-target.y)<1,"button permits a free drag to the requested point")
        }
        try await dragThumbnail(160)
        require(!egg.positioning && egg.panel==nil && defaults.dictionary(forKey:egg.placementKey)==nil,"thumbnail drag leaves sticker locked")
        down=true
        require(egg.command(["op":"drag"])["positioning"] as? Bool==false && egg.panel==nil,"stale thumbnail command cannot start sticker placement")
        down=false
        try await click(".egg-position")
        try await waitFor("document.querySelector('.egg-position').ariaPressed==='true'")
        let dropped=egg.panel!
        try await grabCentre(dropped,to:CGPoint(x:area.minX+area.width*0.647,y:area.minY+area.height*0.472))
        var target=dropped.frame
        try capturePanel(dropped.contentView!,"placement")
        down=false
        egg.tick()
        // Send the new press to the same panel. Never use the card or
        // issue a second "move" command between the drop and pickup.
        func pickUp(_ win:CharacterPanel, kind:String) async throws {
            let origin=win.frame
            require(!win.ignoresMouseEvents && win.releasedAt != nil && !win.positioning && win.isVisible,kind+" can be picked up again on the desktop")
            let pt=CGPoint(x:origin.width/2+11,y:origin.height/2-7)
            pointer=CGPoint(x:origin.minX+pt.x,y:origin.minY+pt.y)
            down=true
            sequence+=1
            win.sendEvent(NSEvent.mouseEvent(with:.leftMouseDown,location:pt,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                windowNumber:win.windowNumber,context:nil,eventNumber:sequence,clickCount:1,pressure:1)!)
            require(win.positioning && win.releasedAt==nil && win.frame==origin && win.alphaValue>0,kind+" resumes on first mouseDown without jumping or keeping the old timeout")
            try await waitFor("document.querySelector('.\(kind)-position').ariaPressed==='true' && !document.querySelector('.\(kind)-hint .lucide-check')")
            pointer.x-=37
            pointer.y+=19
            for _ in 0..<35 {
                if win.frame==origin.offsetBy(dx:-37,dy:19) {break}
                try await Task.sleep(nanoseconds:16_000_000)
            }
            require(win.frame==origin.offsetBy(dx:-37,dy:19),kind+" follows the second grab at the same cursor offset")
        }
        func dropAgain(_ win:CharacterPanel, kind:String) async throws -> TimeInterval {
            down=false
            try await waitFor("document.querySelector('.\(kind)-position').ariaPressed==='true' && document.querySelector('.\(kind)-position').innerText.trim()==='\(chinese ? "完成":"Done")' && !!document.querySelector('.\(kind)-hint .lucide-check')")
            require(win.releasedAt != nil && !win.ignoresMouseEvents && !win.positioning,kind+" new drop leaves the same window available for another grab")
            return win.releasedAt!
        }
        try await waitFor("document.querySelector('.egg-position').ariaPressed==='true' && !document.querySelector('.egg-reset').disabled && !!document.querySelector('.egg-hint .lucide-check')")
        let firstRelease=dropped.releasedAt!
        let originalAnchor=egg.anchor
        require(egg.panel===dropped && dropped.frame==target && originalAnchor.display != nil && egg.clock==nil,"drop saves without starting playback")
        require(dropped.exitElapsed(at:firstRelease+1.999)==nil && dropped.exitElapsed(at:firstRelease+2)==0,"two full seconds before the exit")
        try await pause(until:firstRelease+0.4)
        try save(try await web.takeSnapshot(configuration:nil),"egg-resume-"+a[4])
        egg.pressed()
        require(egg.clock==nil && dropped.contentView?.layer?.sublayers?.first?.animation(forKey:"play")==nil,"ordinary trigger does not steal a placement")
        try await pickUp(dropped,kind:"egg")
        try await pause(until:firstRelease+2.85)
        require(egg.anchor==originalAnchor && egg.positioning && egg.panel===dropped && egg.clock==nil,"long second hold outlives first expiry without committing early")
        let secondRelease=try await dropAgain(dropped,kind:"egg")
        require(egg.anchor != originalAnchor && EggAnchor(defaults.dictionary(forKey:egg.placementKey))==egg.anchor,"second sticker drop replaces the saved point")
        try await pause(until:secondRelease+1.85)
        require(egg.panel===dropped && egg.clock==nil,"second release starts its own full hold")
        try capturePanel(dropped.contentView!,"drop-held")
        try await pause(until:secondRelease+2.21)
        require(egg.panel===dropped && (egg.clock?.phase ?? 0)>EggOneArt.exitStart,"native sticker is in its normal exit after two seconds")
        try capturePanel(dropped.contentView!,"drop-exit")
        require(dropped.ignoresMouseEvents && !dropped.canRegrab,"sticker automatically locks before exit")
        try await waitFor("document.querySelector('.egg-position').ariaPressed==='false'")
        target=dropped.frame
        let savedPoint=egg.anchor
        let savedArea=dropped.screen!.visibleFrame
        try await pause(until:secondRelease+2.65)
        require(egg.panel==nil && egg.timer==nil && dropped.ignoresMouseEvents,"final exit releases panel and timer")
        egg.pressed()
        require(egg.panel?.frame==target && egg.panel?.ignoresMouseEvents==true,"keyboard playback follows exact drop and passes clicks through")
        egg.dismiss()
        down=true
        try await slide("egg",60)
        let scaled=egg.panel!
        require(egg.resizing && scaled.frame.width==134 && scaled.ignoresMouseEvents,"slider immediately previews actual size")
        try await slide("egg",90)
        try await slide("egg",150)
        require(egg.panel===scaled && scaled.frame==target.insetBy(dx:-56,dy:-56) && egg.clock==nil,"slider reuses overlay at the saved point while pressed")
        try capturePanel(scaled.contentView!,"slider")
        down=false
        egg.tick()
        require(!egg.resizing && egg.panel===scaled && egg.clock==nil && scaled.releasedAt != nil && scaled.ignoresMouseEvents && !scaled.canRegrab,"slider release previews the sticker without enabling placement")
        for kind in EggExpression.allCases {
            if kind != egg.expression {try await click("[data-expression=\(kind.rawValue)]")}
            try await waitFor("document.querySelector('.egg-thumb:not(:disabled)')?.dataset.expression==='\(kind.rawValue)'")
            let asset=egg.art!
            require(asset.expression==kind && egg.size==336 && egg.panel==nil && egg.anchor.display != nil,"selection preserves scale and screen \(kind)")
            let first=asset.poses(at:0.72),later=asset.poses(at:1.18)
            require(first.count==asset.sprites.count && first.count==later.count && zip(first,later).dropFirst().contains{
                $0.rotation != $1.rotation || $0.scale != $1.scale || $0.point.x-first[0].point.x != $1.point.x-later[0].point.x
            },"independent detail animation \(kind)")
            let still=asset.poses(at:0.72,reduced:true),stillLater=asset.poses(at:1.18,reduced:true)
            require(zip(still,stillLater).allSatisfy{a,b in
                a.opacity==b.opacity && (a.opacity==0 || a.point==b.point && a.scale==b.scale && a.rotation==b.rotation)
            },"visible layers stay still with Reduce Motion \(kind)")
            egg.pressed()
            egg.dimTestOverlay()
            let currentArea=egg.panel?.screen?.visibleFrame
            let displayed=(egg.panel?.contentView as? EggView)?.art.expression
            print("PLAY",kind.rawValue,displayed?.rawValue ?? "nil","screen",currentArea as Any,"on drop",savedArea,
                  "actual",egg.panel?.frame as Any,"expected",target.insetBy(dx:-56,dy:-56),"unchanged",savedPoint==egg.anchor)
            require((egg.panel?.contentView as? EggView)?.art.expression==kind && egg.panel?.frame==target.insetBy(dx:-56,dy:-56),"trigger plays selected art at drop point \(kind)")
            try await Task.sleep(nanoseconds:880_000_000)
            try capturePanel(egg.panel!.contentView!,kind.rawValue)
        }
        try await click("[data-expression=shock]")
        try await waitFor("document.querySelector('.egg-thumb:not(:disabled)')?.dataset.expression==='shock'")
        require(egg.command(["op":"select","value":"../bad"])["expression"] as? String=="shock","unknown identifier cannot load a file")
        egg.dismiss()
        try await click(".egg-preview")
        try await Task.sleep(nanoseconds:800_000_000)
        require(egg.panel?.frame==target.insetBy(dx:-56,dy:-56),"resizing keeps the chosen centre")
        try capturePanel(egg.panel!.contentView!,"custom")
        try save(try await web.takeSnapshot(configuration:nil),"custom-settings-"+a[4])
        egg.dismiss()
        try await click(".sidebar-bottom nav button")
        try await click("[data-feature=egg-one] button:not(.feature-remove)")
        try await waitFor("document.querySelector('.egg-option [aria-checked=true]') && document.querySelector('.egg-size output')?.textContent==='150%'")
        require(egg.panel==nil && egg.command(["op":"enable","value":true])["visible"] as? Bool == false,"reopening and repeated enable do not replay")
        let second = EggOne(defaults:defaults,directory:art,allowed:{false},secure:{false})
        second.setAdded(true)
        require(second.command(["op":"status"])["enabled"] as? Bool == true && second.panel == nil && second.revealed && second.size==336 && second.anchor==egg.anchor,"unlocked content and free placement survive relaunch")
        require(second.expression == .shock && second.art?.expression == .shock,"last sticker survives relaunch")
        second.pressed()
        require(second.panel?.frame.width==336 && !second.premiere,"first trigger after relaunch stays small")
        second.shutdown()
        try await egg.checkShuffle(web:web,defaults:defaults,folder:art,click:click,wait:waitFor,check:require)
        try save(try await web.takeSnapshot(configuration:nil),"shuffle-"+a[4])
        try await click("[data-mode=fixed]")
        try await waitFor("document.querySelector('.egg-thumb:not(:disabled)')?.dataset.expression==='shock'")
        require(egg.mode == .fixed && egg.art?.expression == .shock,"returning to Fixed restores the previous choice")
        try await click("[data-mode=random]")
        try await waitFor("document.querySelector('[data-mode=random]:not(:disabled)').ariaPressed==='true'")
        try await click("[data-expression=sob]")
        try await waitFor("document.querySelector('.egg-thumb:not(:disabled)')?.dataset.expression==='sob'")
        require(egg.mode == .fixed && egg.expression == .sob && egg.upcoming==nil && egg.warming==nil,"picking a thumbnail exits shuffle and cancels decode")
        try await click("[data-expression=shock]")
        try await waitFor("document.querySelector('.egg-thumb:not(:disabled)')?.dataset.expression==='shock'")
        _=egg.command(["op":"size","size":-2])
        require(egg.anchor==second.anchor && egg.size==336,"invalid size cannot override settings")
        try await click(".egg-reset")
        try await waitFor("document.querySelector('.egg-size output').textContent==='100%' && document.querySelector('.egg-reset').disabled")
        require(egg.anchor==EggAnchor() && egg.size==224,"reset restores original placement")
        require(egg.expression == .shock,"resetting placement keeps the selected sticker")
        try await click(".egg-thumb")
        try await Task.sleep(nanoseconds:90_000_000)
        require(!egg.positioning && egg.panel?.ignoresMouseEvents==true && egg.panel?.canRegrab==false,"reset and clicking the current sticker both leave it locked")
        try await click(".egg-position")
        try await waitFor("document.querySelector('.egg-position').ariaPressed==='true'")
        try await click(".egg-position")
        try await waitFor("document.querySelector('.egg-position').ariaPressed==='false'")
        require(egg.panel==nil && !egg.positioning && egg.timer==nil,"clicking the position button and cancelling leaves no mouse-catching panel")
        try await click(".egg-position")
        try await waitFor("document.querySelector('.egg-position').ariaPressed==='true'")

        egg.setSessionAvailable(false)
        egg.pressed()
        require(egg.panel==nil && egg.timer==nil && egg.tap==nil,"session lock")
        egg.setSessionAvailable(true)
        blocked=true
        egg.pressed()
        require(egg.panel==nil,"secure input")
        blocked=false
        let keys:[CGKeyCode]=[18,19,20,83,84,85]
        func key(_ code:CGKeyCode,_ down:Bool=true,_ flags:CGEventFlags=[]) -> CGEvent {
            let event=CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:down)!
            event.flags=flags
            return event
        }
        for code in keys {
            egg.dismiss()
            let e=key(code,true,code>80 ? .maskNumericPad:[])
            if EggOne.matches(e) { egg.pressed() }
            require(egg.panel != nil && e.getIntegerValueField(.keyboardEventKeycode)==Int64(code),"simulated key \(code) and unchanged keycode")
            e.setIntegerValueField(.keyboardEventAutorepeat,value:1)
            require(!EggOne.matches(e) && !EggOne.matches(key(code,false)) &&
                [CGEventFlags.maskAlternate,.maskCommand,.maskControl,.maskShift,.maskSecondaryFn].allSatisfy{!EggOne.matches(key(code,true,$0))},"repeat, release and modified keys excluded")
        }
        require((0...127).allSatisfy{EggOne.matches(key(CGKeyCode($0))) == keys.contains(CGKeyCode($0))},"only six physical positions")
        let only=egg.panel
        for _ in 0..<30 { egg.pressed() }
        require(egg.panel === only,"burst reuses one panel")
        var motion = EggOneClock(start:0)
        motion.advance(2.42)
        motion.react(2.42)
        motion.advance(2.5)
        require(motion.phase<2.42 && motion.phase>2.25,"continuous retrigger during exit")
        let external=CGRect(x:-1680,y:47,width:1680,height:900)
        let cat=CGRect(x:-343,y:55,width:335,height:210)
        let placed=EggOne.placement(in:external,avoiding:cat)
        require(!cat.intersects(placed) && external.contains(placed) && placed.minY==47,"multi-display and Key Buddy avoidance")
        try await click(".sidebar-bottom nav button")
        for pos in 0...8 {
            let frame=EggOne.placement(in:external,avoiding:nil,anchor:EggAnchor(["position":pos]),size:448)
            require(external.contains(frame) && frame.width==448 && frame.midX==external.minX+224+CGFloat(pos%3)*(external.width-448)/2 && frame.midY==external.maxY-224-CGFloat(pos/3)*(external.height-448)/2,"position \(pos) on external screen")
        }
        for edge in [CGPoint(x:-2000,y:3000),CGPoint(x:200,y:15)] {
            let atEdge=EggAnchor(at:edge,in:external,display:"external")
            require(external.contains(atEdge.frame(in:external,size:448)) && area.contains(atEdge.frame(in:area,size:448)),"drag clamps at edges and remains visible on unplug")
        }
        try await click("[data-feature=egg-one] .feature-remove")
        try await waitFor("document.querySelector('[data-feature=egg-one] .feature-add:not(:disabled)')")
        bridge.sync()
        require(!egg.enabled && egg.panel==nil && egg.timer==nil && egg.localMonitor==nil,"remove stops and forgets the switch")
        try await click("[data-feature=key-buddy] button:not(.feature-remove)")
        try await waitFor("document.querySelectorAll('.buddy-choices img').length===6 && [...document.querySelectorAll('.buddy-choices img')].every(img=>img.naturalWidth>0)")
        try await Task.sleep(nanoseconds:250_000_000)
        try save(try await web.takeSnapshot(configuration:nil),"buddies-"+a[4])
        require(try await web.evaluateJavaScript("""
        (()=>{const section=document.querySelector('.buddy-settings'), card=section.firstElementChild;
          const toggle=card.querySelector('[role=switch]'), choices=card.querySelectorAll('[data-buddy]');
          return section.children.length===2 && card.matches('article[data-collection=cats]') &&
            card.offsetWidth<=412 && card.offsetHeight<=250 && card.scrollWidth<=card.clientWidth &&
            toggle.ariaLabel==='\(chinese ? "猫咪":"Cats")' && toggle.offsetWidth<=36 && toggle.ariaChecked==='false' &&
            card.querySelector('[data-buddy=tuxedo]').ariaPressed==='true' && card.querySelector('[data-buddy=custom]') &&
            choices.length===6 && [...choices].every(c=>c.offsetTop===choices[0].offsetTop && c.scrollWidth<=c.clientWidth) &&
            card.querySelector('.buddy-create') && card.querySelector('.buddy-position') && card.querySelector('.buddy-reset').disabled &&
            card.querySelector('.buddy-size input[min="50"][max="200"][step="5"]').value==='100' && !card.querySelector('select') &&
            [...card.querySelectorAll('.buddy-actions button')].every(b=>b.offsetTop===card.querySelector('.buddy-position').offsetTop) &&
            !/搭子库|Buddy library|当前搭子|Current buddy/.test(section.innerText)
        })()
        """) as? Bool==true,"one compact buddy card contains its switch, saved portrait, custom portrait and settings")
        require(try await web.evaluateJavaScript("""
        (()=>{const grid=document.querySelector('.buddy-settings'), card=grid.firstElementChild;
          const next=grid.querySelector('[data-collection=anya]');
          if(!next || next.querySelector('img').naturalWidth<1 || next.querySelector('[role=switch]').ariaChecked!=='false' ||
             !next.querySelector('.anya-feed') || !next.querySelector('.anya-read') || next.querySelector('.buddy-create'))return false;
          try {
            const fits=()=>{
              const a=card.getBoundingClientRect(),b=next.getBoundingClientRect();
              return grid.scrollWidth<=grid.clientWidth && card.scrollWidth<=card.clientWidth && next.scrollWidth<=next.clientWidth &&
                (grid.clientWidth>=736 ? b.top===a.top && b.left===a.right+16 : b.left===a.left && b.top===a.bottom+16);
            };
            if(!fits())return false;
            return [736,735,1080].every(w=>{grid.style.width=w+'px';return fits()});
          } finally {grid.style.removeProperty('width')}
        })()
        """) as? Bool==true,"next buddy fits on the right or wraps with no horizontal scrolling")
        try await click("[data-collection=anya] [role=switch]:not(:disabled)")
        try await waitFor("document.querySelector('.anya-feed:not(:disabled)') && document.querySelector('[data-collection=anya] [aria-checked=true]')")
        try await Task.sleep(nanoseconds:480_000_000)
        try save(try await web.takeSnapshot(configuration:nil),"anya-on-"+a[4])
        require(buddy.visibleFrame==nil && buddy.anya.occupiedFrame?.height==220,"only Anya turns on at default size")
        try await click(".anya-help[aria-expanded=false]")
        try await waitFor("document.querySelectorAll('#anya-gestures:not([hidden]) dt').length===6")
        require(try await web.evaluateJavaScript("""
        (()=>{const card=document.querySelector('[data-collection=anya]');
          return card.scrollWidth<=card.clientWidth && card.querySelector('.anya-help').ariaExpanded==='true'
            && card.querySelector('#anya-gestures').innerText.includes('\(chinese ? "轻点脸颊":"Tap a cheek")');
        })()
        """) as? Bool==true,"Anya gesture tips fit the compact card in this language")
        try save(try await web.takeSnapshot(configuration:nil),"anya-help-"+a[4])
        try await click(".anya-help[aria-expanded=true]")
        try await waitFor("document.querySelector('#anya-gestures[hidden]')")
        let anyaSelector="[data-collection=anya] .buddy-position"
        let anyaWin=NSApp.windows.first(where:{$0.title=="NuPhy Lab · Anya" && $0.isVisible}) as! CharacterPanel
        let initialPortrait=anyaWin.frame
        xy=try await web.evaluateJavaScript("(()=>{const r=document.querySelector('.anya-interactions .character-choice').getBoundingClientRect();return [r.left+r.width/2,r.top+r.height/2]})()") as! [Double]
        try await dragThumbnail(-119)
        require(!anyaWin.positioning && !anyaWin.canRegrab && anyaWin.frame==initialPortrait,"dragging Anya's picture in settings cannot move her")
        try await click(anyaSelector)
        try await waitFor("document.querySelector('\(anyaSelector)').ariaPressed==='true'")
        try await grabCentre(anyaWin,to:CGPoint(x:area.midX,y:area.midY))
        down=false
        try await waitFor("document.querySelector('\(anyaSelector)').innerText.trim()==='\(chinese ? "完成":"Done")'")
        let savedAnya=anyaWin.frame
        require(anyaWin.canRegrab && buddy.visibleFrame==nil,"only the selected buddy gets a second grab")
        try await click(anyaSelector)
        try await waitFor("document.querySelector('\(anyaSelector)').ariaPressed==='false'")
        require(!anyaWin.canRegrab && !anyaWin.positioning && anyaWin.frame==savedAnya,"Done locks Anya without losing her position")
        _=try await web.evaluateJavaScript("""
          window.anyaDims=0;
          const portrait=document.querySelector('.anya-interactions .character-choice');
          new MutationObserver(records=>{anyaDims+=records.length}).observe(portrait,{attributeFilter:['disabled']});true
        """)
        try await click(".anya-feed:not(:disabled)")
        try await waitFor("document.querySelector('.anya-feed:not(:disabled)')")
        try await Task.sleep(nanoseconds:100_000_000)
        try await click(".anya-read:not(:disabled)")
        try await waitFor("document.querySelector('.anya-read[aria-pressed=true]:not(:disabled)')")
        require(buddy.anya.occupiedFrame?.width==373,"the settings button opens the two-card game on the desktop")
        try await click(".anya-read")
        try await waitFor("document.querySelector('.anya-read[aria-pressed=false]:not(:disabled)')")
        require(try await web.evaluateJavaScript("anyaDims===0") as? Bool==true,"feeding and reading never dim the settings portrait")
        require(anyaWin.frame==savedAnya && buddy.anya.occupiedFrame==anyaWin.placementFrame,"closing the cards restores hit area without resizing the window")
        try await click("[data-collection=anya] [role=switch]:not(:disabled)")
        try await waitFor("document.querySelector('[data-collection=anya] [aria-checked=false]') && document.querySelector('.anya-feed:disabled')")
        require(buddy.anya.occupiedFrame==nil && buddy.visibleFrame==nil,"closing Anya leaves cat controls independent")
        try await click(".buddy-card [role=switch]")
        try await waitFor("document.querySelector('.buddy-card [aria-checked=true]') && document.querySelector('.buddy-visibility')?.innerText==='\(chinese ? "隐藏":"Hide")'")
        try await Task.sleep(nanoseconds:500_000_000)
        try await waitFor("document.querySelector('.buddy-card [role=switch]:not([data-glass-thumb]):not(:disabled)')")
        try save(try await web.takeSnapshot(configuration:nil),"buddies-on-"+a[4])
        try await click(".buddy-visibility")
        try await waitFor("document.querySelector('.buddy-visibility')?.innerText==='\(chinese ? "显示":"Show")'")
        try await click(".buddy-visibility")
        try await waitFor("document.querySelector('.buddy-visibility')?.innerText==='\(chinese ? "隐藏":"Hide")'")
        try await click(".buddy-card [role=switch]")
        try await waitFor("document.querySelector('.buddy-card [aria-checked=false]') && !document.querySelector('.buddy-visibility')")
        try await click(".buddy-create")
        try await waitFor("document.querySelector('.buddy-editor .buddy-photo button')")
        try await Task.sleep(nanoseconds:500_000_000)
        try save(try await web.takeSnapshot(configuration:nil),"buddy-photo-"+a[4])
        require(try await web.evaluateJavaScript("""
            (()=>{const card=document.querySelector('.buddy-card');
              return card.scrollWidth<=card.clientWidth && !!card.querySelector('.buddy-editor') &&
              card.querySelector('[role=switch]').disabled && !card.querySelector('.buddy-photo img')
            })()
            """) as? Bool==true,"photo setup opens inside the same card without choosing a photo")
        try await click(".buddy-editor-title button")
        try await waitFor("!document.querySelector('.buddy-editor') && document.querySelector('.buddy-card [role=switch]:not(:disabled)')")
        require(buddy.visibleFrame==nil && buddy.gallery.activeID=="tuxedo","switch and display controls do not alter the chosen buddy")
        let prefs="NuPhyLab.KeyBuddy"
        let savedBuddy=defaults.dictionary(forKey:prefs) as NSDictionary?
        try await click(".buddy-position")
        try await waitFor("document.querySelector('.buddy-position').ariaPressed==='true'")
        let petPanel=NSApp.windows.first(where:{$0.title=="NuPhy Lab · Key Buddy" && $0.isVisible}) as! CharacterPanel
        require(petPanel.positioning && !petPanel.ignoresMouseEvents,"position button starts buddy placement with the switch off")
        down=true
        petPanel.sendEvent(NSEvent.mouseEvent(with:.leftMouseDown,location:CGPoint(x:petPanel.frame.width/2+12,y:petPanel.frame.height/2-8),modifierFlags:[],timestamp:0,windowNumber:petPanel.windowNumber,context:nil,eventNumber:3,clickCount:1,pressure:1)!)
        pointer=CGPoint(x:area.midX-50,y:area.midY+45)
        try await Task.sleep(nanoseconds:110_000_000)
        require(abs(petPanel.frame.midX-pointer.x+12)<1 && abs(petPanel.frame.midY-pointer.y-8)<1,"buddy drag respects original grab point")
        _=try await web.evaluateJavaScript("!document.body.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true,cancelable:true}))")
        try await waitFor("document.querySelector('.buddy-position').ariaPressed==='false'")
        down=false
        require(buddy.visibleFrame==nil && (defaults.dictionary(forKey:prefs) as NSDictionary?)==savedBuddy,"Escape leaves buddy position unchanged")
        xy=try await web.evaluateJavaScript("(()=>{const r=document.querySelector('[data-buddy=tuxedo]').getBoundingClientRect();return [r.left+r.width/2,r.top+r.height/2]})()") as! [Double]
        try await dragThumbnail(143)
        require(buddy.visibleFrame==nil && (defaults.dictionary(forKey:prefs) as NSDictionary?)==savedBuddy,"dragging the selected cat picture is not placement")
        try await click(".buddy-position")
        try await waitFor("document.querySelector('.buddy-position').ariaPressed==='true'")
        guard let activePanel=NSApp.windows.first(where:{$0.title=="NuPhy Lab · Key Buddy" && $0.isVisible}) as? CharacterPanel else {throw CocoaError(.fileNoSuchFile)}
        try await grabCentre(activePanel,to:CGPoint(x:area.minX+area.width*0.47,y:area.minY+area.height*0.54))
        var spot=activePanel.frame
        let firstPetRelease=try await dropAgain(activePanel,kind:"buddy")
        let firstPoint=CharacterAnchor(saved:defaults.dictionary(forKey:prefs))
        require(firstPoint?.display != nil && buddy.visibleFrame==spot && buddy.gallery.previewID==nil,"buddy drop saves display without opening a gallery preview")
        try await pause(until:firstPetRelease+0.4)
        try save(try await web.takeSnapshot(configuration:nil),"buddy-resume-"+a[4])
        try await pickUp(activePanel,kind:"buddy")
        try await pause(until:firstPetRelease+2.85)
        require(activePanel.isVisible && activePanel.positioning && firstPoint==CharacterAnchor(saved:defaults.dictionary(forKey:prefs)),"held buddy ignores the previous timeout and saves only on release")
        let petReleased=try await dropAgain(activePanel,kind:"buddy")
        require(firstPoint != CharacterAnchor(saved:defaults.dictionary(forKey:prefs)),"the second buddy drop is saved")
        try await pause(until:petReleased+1.85)
        require(activePanel.isVisible && !activePanel.ignoresMouseEvents,"the second buddy release restarts its two seconds")
        try await pause(until:petReleased+2.21)
        require(activePanel.isVisible && activePanel.alphaValue>0.03 && activePanel.alphaValue<0.98,"temporary buddy fades after two seconds")
        require(activePanel.ignoresMouseEvents && !activePanel.canRegrab,"temporary cat locks before fading")
        spot=activePanel.frame
        try await waitFor("document.querySelector('.buddy-position').ariaPressed==='false'")
        try await pause(until:petReleased+2.65)
        require(buddy.visibleFrame==nil && activePanel.ignoresMouseEvents,"temporary buddy leaves after its last release")
        down=true
        try await slide("buddy",50)
        require(buddy.visibleFrame?.width==168,"live buddy preview starts at the smallest size")
        try await slide("buddy",150)
        let enlarged=buddy.visibleFrame!
        require(enlarged.width==503 && abs(enlarged.midX-spot.midX)<1 && abs(enlarged.midY-spot.midY)<1,"buddy resizes live around saved centre")
        try await Task.sleep(nanoseconds:2_500_000_000)
        require(buddy.visibleFrame==enlarged,"holding the slider keeps preview visible past timeout")
        down=false
        try await Task.sleep(nanoseconds:100_000_000)
        let sizePreview=NSApp.windows.first(where:{$0.title=="NuPhy Lab · Key Buddy" && $0.isVisible}) as! CharacterPanel
        require(sizePreview.ignoresMouseEvents && !sizePreview.canRegrab,"cat size preview is locked even with the switch off")
        let restored=KeyBuddy(defaults:defaults,layoutURL:layout,allowed:{false})
        restored.setAdded(true)
        restored.handle(["op":"sizeStart"]) { _,_ in }
        require(restored.visibleFrame==enlarged,"relaunch restores exact size and position while disabled")
        restored.shutdown()
        try await click(".buddy-card [role=switch]")
        try await waitFor("document.querySelector('.buddy-visibility')?.innerText==='\(chinese ? "隐藏":"Hide")'")
        try await slide("buddy",75)
        let resident=NSApp.windows.first(where:{$0.title=="NuPhy Lab · Key Buddy" && $0.isVisible}) as! CharacterPanel
        require(resident.ignoresMouseEvents && !resident.canRegrab && !resident.positioning,"resizing an enabled cat never permits placement")
        try await click(".buddy-position")
        try await waitFor("document.querySelector('.buddy-position').ariaPressed==='true'")
        try await grabCentre(resident,to:CGPoint(x:resident.frame.midX-37,y:resident.frame.midY+19))
        let savedAt=try await dropAgain(resident,kind:"buddy")
        let committed=resident.frame
        try await pickUp(resident,kind:"buddy")
        _=try await web.evaluateJavaScript("!document.body.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true,cancelable:true}))")
        try await waitFor("document.querySelector('.buddy-position').ariaPressed==='false'")
        down=false
        require(resident.frame==committed && resident.ignoresMouseEvents,"Escape after a new grab restores the last saved point")
        try await click(".buddy-position")
        try await waitFor("document.querySelector('.buddy-position').ariaPressed==='true'")
        down=true
        pointer=CGPoint(x:committed.midX+21,y:committed.midY)
        resident.sendEvent(NSEvent.mouseEvent(with:.leftMouseDown,location:CGPoint(x:committed.width/2,y:committed.height/2),modifierFlags:[],timestamp:0,windowNumber:resident.windowNumber,context:nil,eventNumber:80,clickCount:1,pressure:1)!)
        try await Task.sleep(nanoseconds:80_000_000)
        let last=try await dropAgain(resident,kind:"buddy")
        try await pause(until:last+2.45)
        require(last>savedAt && buddy.visibleFrame?.width==251 && buddy.gallery.activeID=="tuxedo" && resident.ignoresMouseEvents && resident.releasedAt==nil,"resident buddy stays visible and returns clicks to desktop after final release")
        try await click(".buddy-visibility")
        try await waitFor("document.querySelector('.buddy-visibility')?.innerText==='\(chinese ? "显示":"Show")'")
        try await slide("buddy",125)
        require(buddy.visibleFrame?.width==419,"hidden buddy can preview size")
        try await Task.sleep(nanoseconds:2_700_000_000)
        require(buddy.visibleFrame==nil,"explicitly hidden buddy stays hidden after preview")
        try await click(".buddy-reset")
        try await waitFor("document.querySelector('.buddy-reset').disabled && document.querySelector('.buddy-size output').textContent==='100%'")
        require(buddy.visibleFrame?.width==335 && defaults.dictionary(forKey:prefs)?["display"]==nil && buddy.gallery.activeID=="tuxedo","reset keeps the same buddy and restores the original size and position")
        try await click(".buddy-card [role=switch]")
        try await waitFor("document.querySelector('.buddy-card [aria-checked=false]')")
        require(buddy.visibleFrame==nil,"turning off cancels a temporary buddy preview")
        defaults.set(["position":"topLeft","size":"large"],forKey:prefs)
        let old=KeyBuddy(defaults:defaults,layoutURL:layout,allowed:{false})
        old.setAdded(true)
        old.handle(["op":"sizeStart"]) {_,_ in}
        require(old.visibleFrame?.width==465 && old.visibleFrame?.minX==area.minX+8 && old.visibleFrame?.maxY==area.maxY-8,"legacy corner and large size survive upgrade")
        old.shutdown()
        try await click(".sidebar-bottom nav button")
        try await click("[data-feature=music] .feature-add")
        try await waitFor("document.querySelector('[data-feature=music] .feature-remove:not(:disabled)')")
        try await click("[data-feature=music] button:not(.feature-remove)")
        try await click(".ml-tabs button:nth-of-type(2)")
        try await waitFor("document.querySelectorAll('.ml-pads [data-music-icon]').length===8")
        require(try await web.evaluateJavaScript("""
            [...document.querySelectorAll('.ml-pads svg *')].every(shape=>
              getComputedStyle(shape).fill==='none' && getComputedStyle(shape).stroke!=='none')
        """) as? Bool == true,"all eight percussion buttons use line graphics")
        try save(try await web.takeSnapshot(configuration:nil),"pads-"+a[4])
        egg.setAdded(true)
        egg.pressed()
        require(egg.panel==nil && !egg.enabled,"re-add stays disabled")
        defaults.set(["position":8,"size":190],forKey:egg.placementKey)
        defaults.removeObject(forKey:egg.expressionKey)
        let legacy=EggOne(defaults:defaults,directory:art,allowed:{false},secure:{false})
        require(legacy.revealed && legacy.size==190 && legacy.anchor==EggAnchor() && legacy.expression == .cheer,"older profiles keep reveal, original sticker and 85% scale")
        defaults.removeObject(forKey:egg.unlockedKey)
        defaults.removeObject(forKey:egg.placementKey)
        defaults.set(true,forKey:egg.preference)
        blocked=true
        let upgrade=EggOne(defaults:defaults,directory:art,allowed:{false},secure:{blocked})
        upgrade.setAdded(true)
        upgrade.pressed()
        require(!upgrade.revealed && upgrade.panel==nil,"upgrading and blocked presses do not consume the first trigger")
        blocked=false
        upgrade.pressed()
        upgrade.dimTestOverlay()
        require(upgrade.premiere && upgrade.panel?.frame==display,"already-enabled profile gets the first reveal on keypress")
        upgrade.shutdown()
        require(!defaults.bool(forKey:egg.unlockedKey) && upgrade.localMonitor==nil,"an interrupted premiere is still undiscovered")
        defaults.set("smug",forKey:egg.expressionKey)
        defaults.set("random",forKey:egg.modeKey)
        defaults.set(["size":202],forKey:egg.placementKey)
        let reset=EggOne(defaults:defaults,directory:art,allowed:{false},secure:{false})
        reset.setAdded(true)
        defer {reset.shutdown()}
        require(reset.command(["op":"status"])["expression"]==nil && reset.upcoming==nil,"reset hides saved choices without prefetch")
        NSApp.sendEvent(NSEvent(cgEvent:key(19))!)
        reset.dimTestOverlay()
        require(reset.premiere && reset.art?.expression == .cheer && reset.panel?.frame==display,"reset always opens with the full-screen original")
        try await Task.sleep(nanoseconds:3_000_000_000)
        let eggStatus=reset.command(["op":"status"])
        require(eggStatus["mode"] as? String=="random" && eggStatus["size"] as? Int==202 && eggStatus["expression"] as? String=="smug","completed premiere restores hidden shuffle, size and fixed selection")
        reset.pressed()
        reset.dimTestOverlay()
        require(!reset.premiere && reset.panel?.frame.width==202 && reset.art?.expression != .cheer,"next trigger uses saved size and avoids a consecutive repeat")
    }

    @MainActor private func checkShuffle(web:WKWebView,defaults:UserDefaults,folder:URL,
        click:(String) async throws -> Void, wait:(String) async throws -> Void,
        check:(Bool,String) -> Void) async throws {
        let all=Set(EggExpression.allCases)
        var deck=EggShuffle()
        var previous:EggExpression? = .cheer
        var orders=Set<[EggExpression]>()
        for _ in 0..<500 {
            var round=[EggExpression]()
            for _ in all {
                let id=deck.peek(after:previous)
                precondition(id != previous && id==deck.peek(after:previous))
                round.append(id)
                deck.consume()
                previous=id
            }
            precondition(Set(round)==all)
            orders.insert(round)
        }
        check(all.count==10 && orders.count>1,"500 shuffled rounds cover every sticker without consecutive repeats or preview consumption")
        let location=anchor
        try await click("[data-mode=random]")
        try await wait("document.querySelector('[data-mode=random]:not(:disabled)')?.ariaPressed==='true' && !document.querySelector('.egg-thumb')")
        check(mode == .random && panel==nil && expression == .shock && shuffle.remaining.count==10,"shuffle keeps the pinned sticker and waits for a trigger")
        check(command(["op":"mode","value":"../invalid"])["mode"] as? String=="random","invalid mode ignored")
        let relaunched=EggOne(defaults:defaults,directory:folder,allowed:{false},secure:{false})
        relaunched.setAdded(true)
        check(relaunched.mode == .random && relaunched.expression == .shock && relaunched.panel==nil,"mode and fixed choice both survive restart")
        relaunched.shutdown()
        let before=shuffle.remaining
        _=command(["op":"sizeStart"])
        dimTestOverlay()
        pressed()
        check(panel?.ignoresMouseEvents==true && shuffle.remaining==before,"adjusting size neither draws nor unlocks")
        dismiss()
        _=command(["op":"move"])
        dimTestOverlay()
        pressed()
        check(positioning && shuffle.remaining==before,"position adjustments do not consume a sticker")
        _=command(["op":"cancel"])
        canPlay={false}
        pressed()
        check(panel==nil && shuffle.remaining==before,"blocked triggers do not consume a sticker")
        canPlay={true}
        var seen=[EggExpression]()
        var reused=true
        for i in 0..<20 {
            for _ in 0..<240 where upcoming==nil {try await Task.sleep(nanoseconds:10_000_000)}
            guard let ready=upcoming else {check(false,"upcoming prepared");return}
            if i==0 {
                try await click(".egg-preview")
                try await wait("!document.querySelector('.egg-preview').disabled")
            } else {pressed()}
            dimTestOverlay()
            guard let current=(panel?.contentView as? EggView)?.art else {check(false,"shuffle plays");return}
            reused = reused && current === ready && !premiere && panel?.ignoresMouseEvents==true
            seen.append(current.expression)
            dismiss()
        }
        check(reused && Set(seen.prefix(10))==all && Set(seen.suffix(10))==all && seen[9] != seen[10],"preview and keyboard use two complete rounds of prepared layers")
        print("SHUFFLE",seen.map{$0.rawValue}.joined(separator:","))
        check(anchor==location && size==336 && expression == .shock && defaults.string(forKey:expressionKey)=="shock","shuffle preserves the fixed choice, location and scale")
        pressed()
        dimTestOverlay()
        let first=panel
        let initial=art?.expression
        for _ in 0..<30 {pressed()}
        check(replayAt != nil && panel===first && first?.contentView?.layer?.animation(forKey:"retire") != nil,"a burst schedules one soft exit")
        for _ in 0..<150 where panel===first {try await Task.sleep(nanoseconds:15_000_000)}
        dimTestOverlay()
        check(replayAt==nil && panel != nil && panel !== first && first?.isVisible==false && art?.expression != initial,"only one different follow-up appears")
        pressed()
        _=command(["op":"sizeStart"])
        dimTestOverlay()
        check(replayAt==nil && panel?.contentView?.layer?.animation(forKey:"retire")==nil,"size adjustment cancels queued handoff")
        dismiss()
        pressed()
        dimTestOverlay()
        pressed()
        setSessionAvailable(false)
        check(panel==nil && replayAt==nil && art==nil && upcoming==nil && warming==nil && timer==nil,"suspension releases both sets of layers and pending play")
        setSessionAvailable(true)
        try await wait("document.querySelector('[data-mode=random]')?.ariaPressed==='true'")
    }
}
