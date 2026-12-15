// Two independent WKWebViews with ephemeral storage. The phone view has no
// native bridge. Only the main Mac test view can approve a connection.
import AppKit
import WebKit
import CoreImage

private final class NoSystemEvents: PadOutput {
    var permitted=true
    var actions=[String]()
    func send(_ op:String,x:Double,y:Double){ actions.append(op) }
    func release(){}
}

private final class Bridge:NSObject,WKScriptMessageHandlerWithReply {
    let receiver:PhoneTrackpad
    let origin:URL
    init(_ pad:PhoneTrackpad,_ url:URL){ receiver=pad;origin=url }
    func userContentController(_ userContentController:WKUserContentController, didReceive message:WKScriptMessage,
                               replyHandler:@escaping (Any?,String?)->Void) {
        guard message.frameInfo.isMainFrame,let url=message.frameInfo.request.url,
              url.host==origin.host,url.port==origin.port,url.scheme==origin.scheme,
              let body=message.body as? [String:Any] else {replyHandler(nil,"Invalid origin");return}
        replyHandler(receiver.command(body),nil)
    }
}

@main struct PairTest {
    static func decode(_ url:String) -> URL? {
        guard let base=url.split(separator:",").last,let bytes=Data(base64Encoded:String(base)),let image=CIImage(data:bytes),
              let detector=CIDetector(ofType:CIDetectorTypeQRCode,context:nil,options:nil) else {return nil}
        let background=CIImage(color:.white).cropped(to:image.extent.insetBy(dx:-32,dy:-32))
        let codes=detector.features(in:image.composited(over:background))
        guard let text=(codes.first as? CIQRCodeFeature)?.messageString else { return nil }
        return URL(string:text)
    }
    @MainActor static func main(){
        let app=NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {try await check();exit(0)} catch {print("WebKit error", (error as NSError).code);exit(3)}
        }
        app.run()
    }
    @MainActor static func check() async throws {
        let args=CommandLine.arguments
        guard let url=URL(string:args[1]),url.host=="127.0.0.1" else {exit(2)}
        let page=try Data(contentsOf:URL(fileURLWithPath:args[2]))
        let sink=NoSystemEvents()
        let receiver=PhoneTrackpad(output:sink,page:{page},networks:{[PadAddress(name:"lo0",ip:"127.0.0.1",mask:0xff000000)]},preferences:nil)
        receiver.sessionAvailable={true}
        let bridge=Bridge(receiver,url)
        var panels=[NSPanel]()
        func view(_ desktop:Bool) -> WKWebView {
            let config=WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            config.preferences.inactiveSchedulingPolicy = .none
            if desktop { config.userContentController.addScriptMessageHandler(bridge,contentWorld:.page,name:"phoneTrackpad") }
            let frame=NSRect(x:0,y:0,width:desktop ? Double(args[3])! : 390,height:desktop ? Double(args[4])! : 844)
            let web=WKWebView(frame:frame,configuration:config)
            let panel=NSPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            panel.isReleasedWhenClosed=false;panel.ignoresMouseEvents=true
            panel.contentView=web;panel.hidesOnDeactivate=false
            panel.setFrameOrigin(NSPoint(x:(NSScreen.main?.visibleFrame.maxX ?? 1400)-6,y:desktop ? 190 : -715))
            panel.orderFrontRegardless();panels.append(panel)
            return web
        }
        defer { receiver.stop();for panel in panels { panel.orderOut(nil) } }
        let mac=view(true), phone=view(false)
        phone.customUserAgent="Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 Mobile Safari"
        func waitFor(_ web:WKWebView,_ condition:String,_ label:String) async throws {
            for _ in 0..<85 {
                if (try? await web.evaluateJavaScript("Boolean("+condition+")") as? Bool) == true {return}
                try await Task.sleep(nanoseconds:100_000_000)
            }
            let info = try? await web.evaluateJavaScript("[document.visibilityState,document.querySelector('h1')?.innerText,document.querySelector('.phone-pair-info h2')?.innerText,typeof window.webkit?.messageHandlers?.phoneTrackpad,document.querySelector('#title')?.innerText].join(' / ')")
            print("Timed out",label,receiver.status()["phase"] ?? "?",info ?? "")
            exit(4)
        }
        func click(_ web:WKWebView,_ selector:String) async throws {
            try await waitFor(web,"document.querySelector('\(selector)')?.offsetWidth>0",selector)
            _=try await web.evaluateJavaScript("document.querySelector('\(selector)').click()")
        }
        mac.load(URLRequest(url:url))
        try await waitFor(mac,"document.querySelector('.app-shell')","launch")
        try await Task.sleep(nanoseconds:400_000_000)
        _=try await mac.evaluateJavaScript("window.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true}))")
        try await click(mac,".sidebar-bottom nav button")
        try await click(mac,"[data-feature=phone-trackpad] .feature-add")
        try await waitFor(mac,"document.querySelector('[data-feature=phone-trackpad] .feature-remove:not(:disabled)')","feature add")
        try await click(mac,"[data-feature=phone-trackpad] button:not(.feature-remove)")
        try await click(mac,".phone-pair-actions button[role=switch]")
        try await waitFor(mac,"document.querySelector('.phone-terms') && !document.querySelector('.phone-pair-art img')","review voice setup")
        guard !receiver.running else {exit(11)}
        try await click(mac,".phone-pair-actions button.secondary")
        try await waitFor(mac,"!document.querySelector('.phone-terms')","cancel review")
        try await click(mac,".phone-pair-actions button.primary")
        try await waitFor(mac,"document.querySelector('.phone-pair-art img')?.naturalWidth>120","QR image")
        guard let qr=try await mac.evaluateJavaScript("document.querySelector('.phone-pair-art img').src") as? String,
              let target=decode(qr),target.host=="127.0.0.1" else {print("Invalid QR image");exit(5)}
        phone.load(URLRequest(url:target))
        try await waitFor(phone,"document.querySelector('#match')?.textContent.length===4 && !location.hash","phone match")
        try await waitFor(mac,"document.querySelector('.phone-pair-art strong')?.textContent.length===4","Mac match")
        let a=try await phone.evaluateJavaScript("document.querySelector('#match').textContent") as? String
        let b=try await mac.evaluateJavaScript("document.querySelector('.phone-pair-art strong').textContent") as? String
        guard a==b, a != nil, sink.actions.isEmpty else {exit(6)}
        try await click(mac,".phone-pair-actions button")
        try await waitFor(phone,"document.querySelector('#pad').offsetHeight>200","touch surface")
        _=try await phone.evaluateJavaScript("window.receipts=[];window.addEventListener('click',e=>receipts.push([e.target.id,e.detail]))")
        try await click(phone,"#left")
        try await click(phone,"#right")
        try await waitFor(mac,"document.querySelector('.phone-pair-actions')?.children.length===2 && document.querySelector('.phone-network')?.innerText.includes('iPhone')","Mac connected")
        try await click(phone,"#voice")
        try await waitFor(phone,"document.getElementById('feedback').offsetHeight>0","visible setup instructions")
        for _ in 0..<25 {
            if sink.actions.count>=2 { break }
            try await Task.sleep(nanoseconds:40_000_000)
        }
        guard sink.actions==["tap","right"] else {
            let state=try await phone.evaluateJavaScript("JSON.stringify([document.visibilityState,window.receipts])")
            print("Unexpected input",sink.actions,receiver.status()["phase"] ?? "?",state);exit(7)
        }
        guard PhoneTrackpad.validSpeed(0.5),PhoneTrackpad.validSpeed(3),PhoneTrackpad.validSpeed(8),
              !PhoneTrackpad.validSpeed(0),!PhoneTrackpad.validSpeed(5.7),!PhoneTrackpad.validSpeed(.nan),!PhoneTrackpad.validSpeed(8.5) else {exit(12)}
        try await click(phone,"#toggle")
        try await waitFor(phone,"document.getElementById('wheelSpeed').value==='3' && document.getElementById('wheelValue').textContent==='3×'","initial speed")
        _=try await phone.evaluateJavaScript("""
            (() => {
                const wheel=document.getElementById('wheelSpeed')
                wheel.value='6.5'
                wheel.dispatchEvent(new Event('input'))
                wheel.dispatchEvent(new Event('change'))
            })()
            """)
        try await waitFor(phone,"document.getElementById('wheelValue').textContent==='6.5×' && document.getElementById('speed').value==='1'","independent speeds")
        try await click(phone,"#full")
        try await waitFor(phone,"document.getElementById('pad').offsetHeight===innerHeight && document.getElementById('pad').offsetWidth===innerWidth && !document.querySelector('header').offsetHeight && !document.getElementById('right').offsetHeight && document.getElementById('rail').offsetHeight>50","pad only layout")
        try await click(phone,"#rail")
        try await waitFor(phone,"document.getElementById('right').offsetHeight>0 && document.querySelector('header').offsetHeight>0","exit")
        for (width,height) in [(390,844),(844,390)] {
            phone.window?.setContentSize(NSSize(width:width,height:height))
            try await waitFor(phone,"innerWidth===\(width) && innerHeight===\(height)","resize")
            try await waitFor(phone,"""
                (() => {
                    const rect=id=>document.getElementById(id).getBoundingClientRect()
                    const pad=rect('pad'), rail=rect('rail'), thumb=rect('thumb'), left=rect('left'), mic=rect('voice')
                    return mic.height>=44 && mic.bottom<=innerHeight+1 &&
                           document.elementFromPoint(mic.x+mic.width/2,mic.y+mic.height/2)?.id==='voice' &&
                           rail.left>=pad.left && rail.right<=pad.right && pad.right-rail.right<=5 &&
                           rail.width>=42 && thumb.width>=24 && thumb.width<=30 && thumb.top>=rail.top &&
                           thumb.bottom<=rail.bottom && Math.abs(thumb.top+thumb.bottom-rail.top-rail.bottom)<2 &&
                           (innerWidth>innerHeight ? left.right<=pad.left : left.top>=pad.bottom)
                })()
                ""","pad and scroll handle")
            _=try await phone.evaluateJavaScript("document.getElementById('rail').dispatchEvent(new KeyboardEvent('keydown',{key:'ArrowDown'}))")
        }
        for _ in 0..<25 {
            if sink.actions.count>=4 {break}
            try await Task.sleep(nanoseconds:40_000_000)
        }
        guard sink.actions==["tap","right","scroll","scroll"] else {exit(9)}
        try await waitFor(mac,"[...document.querySelectorAll('.phone-pad button,.phone-pad h2,.phone-pad p')].every(e=>e.scrollWidth<=e.clientWidth+1)","no text overflow")
        guard receiver.status()["voiceRequested"] as? Bool == true else {exit(10)}
        try await click(mac,".phone-pair-actions button.secondary")
        try await waitFor(phone,"document.querySelector('#desk').hidden && !document.querySelector('#wait').hidden","phone disconnected")
        guard !receiver.running else {exit(8)}
        print("WebKit passed",args[3],args[4],"add voice review cancel QR confirm tap right mic request speed full exit portrait landscape scroll stop")
    }
}
