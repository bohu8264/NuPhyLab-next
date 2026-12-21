import AppKit
import WebKit

// Use a throwaway suite, a real local WebKit renderer and in-process mouse
// events only. No hardware, accessibility access or user's preferences.
@main struct AnyaChecks {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); exit(0) } catch { print("ERROR",error); exit(2) }
        }
        app.run()
    }
    @MainActor static func run() async throws {
        let activity=ProcessInfo.processInfo.beginActivity(options:[.userInitiated,.latencyCritical],reason:"Sample desktop gesture animation")
        defer {ProcessInfo.processInfo.endActivity(activity)}
        let args = CommandLine.arguments
        let directory = URL(fileURLWithPath:args[1],isDirectory:true)
        let output = URL(fileURLWithPath:args[2],isDirectory:true)
        let suite = "lab.anya.check."+UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer {defaults.removePersistentDomain(forName:suite)}
        let owner = KeyBuddy(defaults:defaults,layoutURL:URL(fileURLWithPath:args[3]),anyaDirectory:directory,allowed:{false})
        let area = NSScreen.main!.visibleFrame
        var cursor = CGPoint(x:area.midX,y:area.midY),down = false
        owner.pointer = {cursor};owner.holding = {down}
        func check(_ ok:Bool,_ what:String){
            guard ok else {print("FAILED",what);exit(1)}
            print("PASS",what)
        }
        func pause(_ ms:Int) async throws { try await Task.sleep(nanoseconds:UInt64(ms)*1_000_000) }
        @discardableResult func op(_ s:String,_ value:Any?=nil)->[String:Any] {
            var message:[String:Any]=["companion":"anya","op":s,"language":"zh"]
            message["value"]=value
            var reply:[String:Any]=[:]
            owner.handle(message){ reply=$0 as? [String:Any] ?? [:]; if let error=$1 {print(error)} }
            return reply
        }
        func findPanel()->CharacterPanel? {
            NSApp.windows.first(where:{$0.title=="NuPhy Lab · Anya" && $0.isVisible}) as? CharacterPanel
        }
        defer {owner.shutdown()}
        owner.setAdded(true)
        check(op("status")["enabled"] as? Bool==false && findPanel()==nil,"no surprise enable")
        op("enable",true)
        let panel=findPanel()!
        var portrait: CGRect { panel.placementFrame }
        panel.alphaValue=0.002
        let web=panel.contentView as! WKWebView
        func evaluate(_ expression:String) async throws -> Any {try await web.evaluateJavaScript(expression) ?? NSNull()}
        func waitFor(_ condition:String,_ label:String) async throws {
            for _ in 0..<150 {
                if let ok=try? await evaluate("Boolean("+condition+")") as? Bool,ok {check(true,label);return}
                try await pause(40)
            }
            print("Timed out",condition,op("status"),web.url as Any,
                  (try? await evaluate("[document.readyState,typeof window.anya,document.querySelector('.ac-face')?.outerHTML.slice(0,380)]")) ?? "-")
            throw CocoaError(.fileReadUnknown)
        }
        func save(_ label:String) async throws {
            let capture=WKSnapshotConfiguration()
            if label != "game", let bounds=panel.placementBounds {
                capture.rect=web.convert(bounds,from:nil)
            }
            let image=try await web.takeSnapshot(configuration:capture)
            let rep=NSBitmapImageRep(data:image.tiffRepresentation!)!
            try rep.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent(label+".png"))
        }
        func click(count:Int=1) {
            let pt=panel.convertPoint(fromScreen:cursor)
            panel.sendEvent(NSEvent.mouseEvent(with:.leftMouseDown,location:pt,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                windowNumber:panel.windowNumber,context:nil,eventNumber:11,clickCount:count,pressure:1)!)
        }
        let expression="document.querySelector('.ac-face').dataset.reaction"
        try await waitFor("document.querySelector('.ac-face')?.offsetWidth>0 && "+expression+"==='2'","bundle decoded and drew a single living portrait")
        try await pause(220)
        try await save("idle")
        check(!panel.canBecomeKey && !panel.isOpaque && panel.level == .floating && panel.styleMask.contains(.nonactivatingPanel),"non-activating floating transparent window")
        check(portrait.size==CGSize(width:187,height:220) && area.contains(panel.frame) && panel.ignoresMouseEvents,"default corner passes outside clicks through")
        check(try await evaluate("document.querySelectorAll('canvas').length===1") as? Bool==true,"one canvas")
        check(KeyBuddyAnya.hitFigure(x:0.079,y:0.95,tucked:false) &&
              !KeyBuddyAnya.hitFigure(x:0,y:0.91,tucked:false),"shoes are interactive and the gap between them passes clicks through")
        check(KeyBuddyAnya.hitFigure(x:0.152,y:0.485,tucked:false) &&
              !KeyBuddyAnya.hitFigure(x:0.22,y:0.49,tucked:false) &&
              !KeyBuddyAnya.hitFigure(x:0.19,y:0.721,tucked:false),
              "elbow follows the resting pose, beside the forearm and skirt passes through")
        // Check the rendered panel, including its CSS mask and scaling. The
        // local WebKit canvas cannot expose file-backed pixels to page JS.
        func bounds(_ label:String) throws -> [Double] {
            let rep=NSBitmapImageRep(data:try Data(contentsOf:output.appendingPathComponent(label+".png")))!
            let w=rep.pixelsWide,h=rep.pixelsHigh
            func opaque(_ x:Int,_ y:Int) -> Bool { (rep.colorAt(x:x,y:y)?.alphaComponent ?? 0)>0.48 }
            var top=h,bottom = -1
            for y in 0..<h {
                for x in stride(from:0,to:w,by:2) where opaque(x,y) {
                    top=min(y,top);bottom=max(y,bottom);break
                }
            }
            let feet=opaque(w*405/1000,h*95/100) && opaque(w*595/1000,h*95/100) && !opaque(w/2,h*9/10)
            return [Double(top)/Double(h),Double(bottom)/Double(h),feet ? 1:0]
        }
        let idle=try bounds("idle")
        check(idle[0]>0.02 && idle[1]>0.95 && idle[1]<0.99 && idle[2]==1,"crown and both shoes visible without clipping")
        // Capture the full sequence, including any intermediate expression
        // that might flash between two snapshots of the same action.
        _=try await evaluate("""
          window.sequence=[];
          new MutationObserver(records=>{
            for(const record of records)sequence.push(record.oldValue);
          }).observe(document.querySelector('.ac-face'),{attributeFilter:['data-reaction'],attributeOldValue:true});
          true
          """)
        func trace(_ name:String, _ wanted:String) async throws {
            // Use the full authored movement, including the arm returning to the waist.
            // A short fixed delay may sample the middle of a correctly timed action.
            if wanted.hasSuffix(">2") {
                try await waitFor(expression+"==='2'",name+" settled")
            }
            let ids=try await evaluate("sequence.splice(0).concat("+expression+").join('>')") as! String
            print("TRACE",name,ids)
            check(ids==wanted,name+" exact reaction sequence")
        }
        func point(_ x:CGFloat,_ y:CGFloat) -> CGPoint {
            CGPoint(x:portrait.midX+portrait.height*x,y:portrait.maxY-portrait.height*y)
        }
        func displayNotice() {
            // Reproduce the redundant notifications observed during interactions.
            NotificationCenter.default.post(name:NSApplication.didChangeScreenParametersNotification,object:NSApp)
        }
        func stroke(_ xs:[CGFloat],_ y:CGFloat) async throws {
            cursor=point(xs[0],y)
            try await pause(100)
            for (a,b) in zip(xs,xs.dropFirst()){
                for step in 1...10 {
                    cursor=point(a+(b-a)*CGFloat(step)/10,y)
                    try await pause(25)
                }
            }
        }
        cursor=point(0,0.22)
        try await pause(110)
        check(!panel.ignoresMouseEvents,"accepts touches on her head")
        down=true
        click()
        for _ in 0..<12 { displayNotice();try await pause(16) }
        try await pause(128)
        try await save("pressed")
        let held=try bounds("pressed")
        check(held[0]>idle[0]+0.016 && abs(held[1]-idle[1])<0.003 && held[2]==1,"press bends knees with both shoes planted")
        down=false
        try await waitFor(expression+"==='4'","pat squints")
        try await pause(305)
        try await save("pat")
        try await pause(2220)
        try await trace("head tap","2>4>2")
        for i in 0...48 {
            let a=CGFloat(i)*CGFloat.pi/24
            if i%4==0 { displayNotice() }
            cursor=point(0.26*cos(a),0.46+0.26*sin(a))
            try await pause(34)
        }
        try await pause(815)
        try await save("circle")
        try await pause(1860)
        try await trace("slow circle","2>3>2")
        cursor=point(-1.25,0.45)
        try await pause(85)
        cursor=point(0,0.45)
        try await pause(2520)
        try await trace("fast arrival and rest","2")
        for side in [-1,1] {
            cursor=point(CGFloat(side)*0.053,0.247)
            try await pause(110)
            click()
            let id=side<0 ? "17":"18"
            try await waitFor(expression+"==='"+id+"'","cheek wink "+id)
            try await pause(845)
            try await save("wink-"+id)
            try await pause(670)
            try await trace("cheek "+id,"2>"+id+">2")
        }
        try await stroke([-0.125,0.125,-0.125],0.155)
        try await waitFor(expression+"==='6'","rubbing her hair earns a laugh")
        try await pause(790)
        try await save("rub")
        try await pause(1420)
        try await trace("rub","2>6>2")
        // Record draws in this isolated renderer only. A greeting should
        // never borrow the startled hands. A bite should be painted at
        // the flight endpoint before retreating behind the lips.
        _=try await evaluate("""
          window.handoffs=[];window.surprisedHands=0;
          const originalDraw=CanvasRenderingContext2D.prototype.drawImage;
          CanvasRenderingContext2D.prototype.drawImage=function(img,...args){
            if(img.src?.endsWith('/7.webp'))surprisedHands++;
            if(img.src?.endsWith('/peanut.svg')){
              const pose=this.getTransform();
              handoffs.push([performance.now(),pose.e/this.canvas.width,pose.f/this.canvas.height,
                             args[2]*Math.hypot(pose.a,pose.b)/this.canvas.height]);
            }
            return originalDraw.call(this,img,...args);
          };true
        """)
        func checkBite(_ kind:String) async throws {
            let frames=try await evaluate("handoffs.splice(0)") as! [[Double]]
            guard let first=frames.first,let last=frames.last else {check(false,kind+" bite drawn");return}
            check(abs(first[1]-0.5)<0.001 && abs(first[2]-0.3176)<0.001 && abs(first[3]-0.064)<0.001,kind+" first bite matches the flight endpoint")
            print("BITE",kind,frames.count,last[0]-first[0],first,last)
            check(frames.count>=5 && last[0]-first[0]>180 && last[3]>first[3]*0.6 && last[2]<first[2]-0.005,kind+" bite moves behind the lips without shrinking to zero")
            check(!NSApp.windows.contains(where:{$0.title=="NuPhy Lab · Peanut" && $0.isVisible}),kind+" finished flight released")
        }
        try await stroke([-0.95,-0.52,-0.95,-0.52],0.34)
        try await waitFor(expression+"==='19'","waves back with the near hand")
        try await pause(920)
        try await save("wave-left")
        try await pause(254)
        try await save("wave-back")
        try await pause(1170)
        try await trace("wave","2>19>2")
        try await stroke([0.95,0.52,0.95,0.52],0.34)
        try await waitFor(expression+"==='20'","waves back with the right hand")
        try await pause(1090)
        try await save("wave-right")
        try await pause(1180)
        try await trace("wave right","2>20>2")
        check(try await evaluate("surprisedHands===0") as? Bool==true,"both greetings use their own open palm")
        let surface=panel.frame, home=portrait
        _=try await evaluate("""
          window.geometry=new Set();window.frames=0;window.sampling=true;
          window.initialCanvas=document.querySelector('.ac-portrait');
          function sampleSurface(){
            const c=document.querySelector('.ac-portrait'), b=c.getBoundingClientRect();
            geometry.add([c===initialCanvas,innerWidth,innerHeight,b.left,b.top,b.width,b.height].join(','));
            frames++;
            if(sampling)requestAnimationFrame(sampleSurface);
          }
          sampleSurface();true
        """)
        cursor=CGPoint(x:home.minX-93,y:home.midY)
        try await pause(100)
        check(panel.ignoresMouseEvents && owner.anya.occupiedFrame==home,"hidden cards pass clicks and leave space for Easter Eggs")
        cursor=CGPoint(x:area.midX,y:area.midY)
        op("feed",false)
        try await waitFor(expression+"==='12'","tracks tossed peanut")
        try await waitFor(expression+"==='16'","hands reach up")
        try await pause(345)
        try await save("feed")
        try await waitFor(expression+"==='4'","chews")
        try await pause(410)
        try await checkBite("throw")
        try await save("delighted")
        try await pause(1240)
        try await trace("one bite","2>12>16>4>2")
        down=true
        op("feed",true)
        try await waitFor(expression+"==='12'","tracks a held peanut")
        cursor=CGPoint(x:portrait.midX,y:portrait.midY)
        try await waitFor(expression+"==='16'","reaches for the dragged peanut")
        displayNotice()
        down=false
        try await waitFor(expression+"==='4'","eats when the peanut is released nearby")
        try await pause(330)
        try await checkBite("drop")
        cursor=CGPoint(x:area.midX,y:area.midY)
        op("game")
        check(panel.frame==surface && portrait==home && owner.anya.occupiedFrame==surface,"opening the cards preserves the portrait and WebKit surface")
        try await waitFor("!document.querySelector('.ac-mini').hidden && "+expression+"==='1'","eyes shut for guessing")
        try await pause(390)
        try await save("game")
        let pt=try await evaluate("(()=>{const b=document.querySelector('.ac-pick').getBoundingClientRect();return [b.x+b.width/2,b.y+b.height/2]})()") as! [Double]
        cursor=CGPoint(x:panel.frame.minX+pt[0],y:panel.frame.maxY-pt[1])
        try await waitFor(expression+"==='13'","one eye peeks at hovered card")
        click()
        try await waitFor("document.querySelector('.ac-pick').classList.contains('ac-nut') && "+expression+"==='5'","picks the hovered card")
        try await pause(3070)
        check(op("status")["game"] as? Bool==false && portrait==home && panel.frame==surface && owner.anya.occupiedFrame==home,"cards close without moving resident")
        try await trace("interrupt feeding for a game","2>12>16>4>1>13>5>2")
        op("feed",false)
        try await waitFor("handoffs.length>0","first peanut reached portrait")
        down=true
        cursor=point(-0.19,0.43)
        op("feed",true)
        try await pause(370)
        check(NSApp.windows.filter{$0.title=="NuPhy Lab · Peanut" && $0.isVisible}.count==1,"first handoff cannot remove the next peanut")
        _=try await evaluate("handoffs.length=0;sequence.length=0;true")
        down=false
        try await waitFor(expression+"==='4'","second peanut eaten")
        try await pause(400)
        try await checkBite("repeated feeding")
        try await pause(1150)
        try await trace("last peanut","16>4>2")
        check(try await evaluate("sampling=false;frames>60 && geometry.size===1 && initialCanvas===document.querySelector('.ac-portrait')") as? Bool==true,"same canvas and bounds on every feeding and game frame")
        cursor=CGPoint(x:portrait.midX,y:portrait.midY)
        try await pause(90)
        click()
        try await pause(85)
        click(count:2)
        for _ in 0..<24 { displayNotice();try await pause(16) }
        try await pause(186)
        try await save("tucked")
        check(op("status")["tucked"] as? Bool==true && panel.ignoresMouseEvents,"tucked, clear area passes clicks")
        check(!panel.positioning && !panel.canRegrab,"redundant display notifications preserve the tucked state and position lock")
        cursor.y=panel.frame.minY+15
        try await pause(110)
        click()
        try await pause(1250)
        check(op("status")["tucked"] as? Bool==false,"click hair to recall")
        try await trace("double click and recall","2>13>5>2")
        let key="NuPhyLab.KeyBuddy.Anya"
        func lockedDrag(_ label:String) async throws {
            let frame=panel.frame, profile=defaults.dictionary(forKey:key) as NSDictionary?
            cursor=point(0,0.3)
            try await pause(120)
            check(!panel.ignoresMouseEvents && !panel.positioning && !panel.canRegrab,label+" accepts gestures only")
            down=true;click()
            cursor.x-=48;cursor.y+=12
            try await pause(150)
            check(!panel.positioning && panel.frame==frame,label+" locked while held")
            cursor=point(0,0.3)
            down=false
            try await pause(640)
            check(!panel.positioning && !panel.canRegrab && panel.frame==frame &&
                defaults.dictionary(forKey:key) as NSDictionary? == profile,label+" release preserves location and profile")
            try await trace(label,"2")
        }
        down=true
        check(op("drag")["positioning"] as? Bool==false,"obsolete thumbnail drag cannot unlock the portrait")
        down=false
        try await lockedDrag("ordinary press and drag")
        check(op("move")["positioning"] as? Bool==true,"position button unlocks the resident")
        for i in 0..<2 {
            cursor=CGPoint(x:portrait.midX+9,y:portrait.midY-5)
            try await pause(100)
            down=true;click()
            cursor=CGPoint(x:area.midX-CGFloat(i*90),y:area.midY+CGFloat(i*60))
            try await pause(180)
            check(panel.positioning && abs(portrait.midX-cursor.x+9)<1 && abs(portrait.midY-cursor.y-5)<1,"explicit placement at original offset #"+String(i))
            down=false; try await pause(130)
            check(!panel.positioning && panel.canRegrab && op("status")["placed"] as? Bool==true && op("status")["custom"] as? Bool==true,"drop keeps the adjustment open #"+String(i))
        }
        try await pause(2100)
        try await trace("two grabs and drops","2>12>2>12>2")
        try await lockedDrag("after automatic lock")
        op("move")
        down=true;click()
        cursor.x+=18
        try await pause(120)
        down=false;try await pause(110)
        let committed=panel.frame
        check(panel.canRegrab && op("cancel")["placed"] as? Bool==false && panel.frame==committed,"Done locks immediately at the last drop")
        try await trace("finish placement","2>12>2")
        try await lockedDrag("after Done")
        op("move")
        down=true;click()
        cursor.x+=40
        try await pause(110)
        check(panel.frame != committed && op("dismiss")["positioning"] as? Bool==false && panel.frame==committed,"leaving settings cancels only the unsaved drag")
        down=false
        try await pause(150)
        try await trace("leave settings","2>12>2")
        let saved=portrait
        op("size",330);try await pause(270)
        try await save("resized")
        check(portrait.height==330 && abs(portrait.midX-saved.midX)<1,"live resize at saved centre")
        try await lockedDrag("after resize")
        owner.setSessionAvailable(false)
        check(findPanel()==nil,"sleep suspends resident")
        owner.setSessionAvailable(true)
        check(findPanel()?.frame.height==330 && findPanel()?.frame==panel.frame,"wake restores position and size")
        op("enable",false)
        check(findPanel()==nil && owner.visibleFrame==nil,"independent off switch")
        op("size",110)
        check(findPanel()?.frame.height==110 && op("status")["enabled"] as? Bool==false,"temporary preview without enabling")
        try await pause(1740)
        check(findPanel()?.ignoresMouseEvents==true && findPanel()?.canRegrab==false,"temporary size preview holds without accepting a drag")
        try await pause(990)
        check(findPanel()==nil,"preview releases window")
        op("enable",true)
        owner.setAdded(false)
        owner.setAdded(true)
        check(findPanel()==nil && op("status")["enabled"] as? Bool==false,"removing and readding keeps both off")
    }
}
