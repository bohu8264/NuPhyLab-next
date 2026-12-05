import AppKit
import CoreImage
import WebKit
import AVFoundation

struct PaintCheckError: Error, CustomStringConvertible { let description: String }
func requirePaint(_ ok: Bool, _ why: String) throws { if !ok { throw PaintCheckError(description: why) } }

@MainActor final class PaintWindowBridge: NSObject, WKScriptMessageHandlerWithReply {
    var receipt = [String]()
    var token: String?
    var deny = true
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard message.frameInfo.isMainFrame, message.frameInfo.securityOrigin.host == "127.0.0.1",
              let data = message.body as? [String: String], let op = data["op"] else {
            replyHandler(nil, "Unexpected test request"); return
        }
        guard let id=data["id"] else {replyHandler(nil,"Missing drawing session");return}
        receipt.append(op)
        if op == "start" { token=id }
        if op == "stop", token==id { token=nil }
        replyHandler(true, nil)
        if op == "start", deny, let page=message.webView {
            _ = page.callAsyncJavaScript("window.dispatchEvent(new CustomEvent('nuphylab:air-paint',{detail:{id,kind:'denied'}}));return true", arguments:["id":id],in:nil,in:.page,completionHandler:nil)
        }
    }
}

@main struct PaintCheck {
    @MainActor static func main() {
        let a=CommandLine.arguments
        guard a.count==6, let url=URL(string:a[1]), url.host=="127.0.0.1" else { exit(2) }
        _=NSApplication.shared; NSApp.setActivationPolicy(.accessory)
        Task { @MainActor in
            let english=a[2]=="en", connected=a[3]=="usb"
            let config=WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            let bridge=PaintWindowBridge()
            config.userContentController.addScriptMessageHandler(bridge,contentWorld:.page,name:"airPaint")
            let view=WKWebView(frame:NSRect(x:0,y:0,width:english ? 870 : 1080,height:720),configuration:config)
            let window=NSPanel(contentRect:view.frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            window.contentView=view;window.ignoresMouseEvents=true
            window.setFrameOrigin(.init(x:-3400,y:-1200));window.orderBack(nil)
            @MainActor func run(_ source:String) async throws { _ = try await view.evaluateJavaScript(source+";true") }
            @MainActor func check(_ source:String) async throws {
                for _ in 0..<120 {
                    if (try? await view.evaluateJavaScript(source)) as? Bool == true {return}
                    try await Task.sleep(nanoseconds:60_000_000)
                }
                throw PaintCheckError(description:source)
            }
            @MainActor func tap(_ text:String,_ container:String="document") async throws {
                let query="Array.from("+container+".querySelectorAll('button')).find(b=>b.textContent.trim()==="+String(reflecting:text)+"&&!b.disabled)"
                try await check("Boolean("+query+")");try await run("("+query+").click()")
            }
            @MainActor func event(_ kind:String,_ id:String,_ point:CGPoint?=nil) async throws {
                var detail:[String:Any]=["id":id,"kind":kind]
                if let point {detail["x"]=point.x;detail["y"]=point.y}
                let payload=try JSONSerialization.data(withJSONObject:detail)
                guard let json=String(data:payload,encoding:.utf8) else {throw PaintCheckError(description:"event encoding")}
                try await run("window.dispatchEvent(new CustomEvent('nuphylab:air-paint',{detail:"+json+"}))")
            }
            do {
                view.load(URLRequest(url:url))
                try await tap(english ? "Later":"稍后","document.querySelector('[role=dialog]')")
                let tab="document.querySelector('[data-voice-tab=air-paint]')"
                try await check("Boolean("+tab+")");try await run(tab+".click()")
                try await check("!document.querySelector('.library-light-controls')")
                let root="document.querySelector('.air-paint')"
                let start=english ? "Start painting":"开始光绘", done=english ? "Finish recording":"结束录制"
                let sync="document.querySelector('.air-paint [role=switch]')"
                try await check(sync+"?.getAttribute('aria-checked')==='false'")
                try await check(sync+".disabled==="+(connected ? "false":"true"))
                if connected {try await run(sync+".click()")}
                try await tap(start,root)
                try await check("document.querySelector('.air-paint [role=alert]')?.textContent.includes('"+(english ? "Allow":"允许")+"')")
                try requirePaint(bridge.receipt.filter{$0=="start"}.count==1,"initial visit opened camera automatically")
                bridge.deny=false
                try await tap(start,root)
                guard let id=bridge.token else {throw PaintCheckError(description:"missing token")}
                try await event("ready",id)
                if connected { try await check("document.querySelector('.air-paint-sync-status').textContent==='Syncing to keyboard'") }
                let startTime=ProcessInfo.processInfo.systemUptime
                if !connected {
                    try await Task.sleep(nanoseconds:13_100_000_000)
                    try requirePaint(bridge.token==id,"Waiting for a hand ended after the old idle deadline")
                }
                try await event("point","00000000-0000-0000-0000-000000000000",CGPoint(x:0.5,y:0.5))
                try await check("document.querySelector('.air-paint-state').textContent.includes('"+(english ? "Raise":"抬起")+"')")
                let dark="Array.from(document.querySelectorAll('.air-paint-surface .key[style]')).filter(e=>e.style.getPropertyValue('--key-color')).every(e=>e.style.getPropertyValue('--key-color')==='#000000')"
                try await check("document.querySelectorAll('.air-paint-surface .key[style]').length>60 && "+dark)
                for i in 0..<25 {
                    try await event("point",id,CGPoint(x:0.01+0.001*sin(Double(i)),y:0.46))
                    try await Task.sleep(nanoseconds:33_000_000)
                }
                try await check(dark)
                if !connected {try await event("point",id,CGPoint(x:0.10,y:0.47))}
                try await Task.sleep(nanoseconds:40_000_000)
                try await event("point",id,CGPoint(x:0.14,y:0.42))
                try await check("!("+dark+")")
                for i in 0..<27 {
                    try await event("point",id,CGPoint(x:0.14,y:0.42+0.001*sin(Double(i))))
                    try await Task.sleep(nanoseconds:34_000_000)
                }
                try await check(dark)
                let directory=URL(fileURLWithPath:a[4])
                let files=try FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil)
                    .filter{$0.pathExtension=="png"}.sorted{$0.lastPathComponent<$1.lastPathComponent}
                let ctx=CIContext(), tracker=AirPaintTracker()
                var count=0,occupied=Set<Int>()
                for (i,path) in files.enumerated() {
                    guard let image=CIImage(contentsOf:path) else {continue}
                    var buffer:CVPixelBuffer?
                    CVPixelBufferCreate(nil,Int(image.extent.width),Int(image.extent.height),kCVPixelFormatType_32BGRA,
                                        [kCVPixelBufferIOSurfacePropertiesKey:[:] as NSDictionary] as CFDictionary,&buffer)
                    guard let buffer else {throw PaintCheckError(description:"pixel buffer")}
                    ctx.render(image,to:buffer)
                    let point=try tracker.point(in:buffer,at:Double(i)/30)
                    if let point {count+=1;occupied.insert(Int(point.x*20)*20+Int(point.y*20))}
                    try await event("point",id,point)
                    try await Task.sleep(nanoseconds:30_000_000)
                }
                try requirePaint(count>=8 && occupied.count>=3,"public footage missing a moving tracked finger: "+String(count)+" / "+String(occupied.count))
                if !connected {
                    let remaining=max(0,28-(ProcessInfo.processInfo.systemUptime-startTime))
                    try await Task.sleep(nanoseconds:UInt64(remaining*1_000_000_000))
                    try requirePaint(bridge.token==id,"Drawing ended at the old timeout")
                    try await event("point",id,CGPoint(x:0.9,y:0.4))
                }
                let sessionSeconds=ProcessInfo.processInfo.systemUptime-startTime
                try requirePaint(bridge.token==id,"Drawing ended before Finish recording")
                try await tap(done,root)
                if connected {try await check("document.querySelector('.air-paint-sync-status').textContent!=='Syncing to keyboard'")}
                try await tap(english ? "Preview animation":"预览动画",root)
                try await check("document.querySelector('.air-paint-state').textContent.includes('"+(english ? "Previewing":"正在预览")+"')")
                try await tap(english ? "Stop preview":"停止预览",root)
                try await check(dark)
                try await run("var brush=document.querySelectorAll('.air-paint select')[1];brush.value='ripple';brush.dispatchEvent(new Event('change',{bubbles:true}))")
                let save=english ? "Save artwork":"保存作品", dialog="document.querySelector('[role=dialog]')"
                try await tap(save,root)
                try await check("Boolean(document.querySelector('[role=dialog] input'))")
                try await run("var field=document.querySelector('[role=dialog] input');Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(field,'Finger trail QA');field.dispatchEvent(new Event('input',{bubbles:true}))")
                try await tap(save,dialog)
                let viewSaved=english ? "View in Library":"在作品库查看"
                if connected {try await tap(english ? "Play on keyboard":"播放到键盘",root)}
                try await tap(viewSaved,root)
                try await check("Array.from(document.querySelectorAll('.lab-library-item h3')).some(el=>el.textContent==='Finger trail QA')")
                try await check("!document.querySelector('.library-light-controls')")
                try await run("document.querySelector('.lab-library-item-actions button').click()")
                let discard=english ? "Discard changes and open":"放弃修改并打开"
                try await check("Boolean(document.querySelector('.v5-frame-chip')||Array.from(document.querySelectorAll('[role=dialog] button')).some(b=>b.textContent.trim()==="+String(reflecting:discard)+"))")
                if (try await view.evaluateJavaScript("Boolean(document.querySelector('[role=dialog]'))")) as? Bool == true {
                    try await tap(discard,"document.querySelector('[role=dialog]')")
                }
                try await check("document.querySelectorAll('.v5-frame-chip').length>=10")
                try await run("document.querySelectorAll('.v5-frame-chip')[3].click()")
                try await check("document.querySelectorAll('.v5-frame-chip')[3].classList.contains('active')")
                try await check("Boolean("+tab+")");try await run(tab+".click()")
                try await tap(start,root)
                guard let overloadToken=bridge.token else {throw PaintCheckError(description:"missing pressure test session")}
                try await event("overload",overloadToken)
                try await check("document.querySelector('.air-paint [role=alert]')?.textContent.includes('"+(english ? "too hot":"温度过高")+"')")
                try requirePaint(bridge.token==nil,"Pressure signal failed to close camera")
                try await check("Array.from(document.querySelectorAll('.air-paint-actions button')).some(b=>b.textContent==="+String(reflecting:english ? "Preview animation":"预览动画")+")")
                try await tap(start,root)
                try await run("document.querySelector('[data-voice-tab=paint]').click()")
                for _ in 0..<50 where bridge.token != nil {try await Task.sleep(nanoseconds:30_000_000)}
                try requirePaint(bridge.token==nil,"leaving tab did not close capture")
                try await run(tab+".click()")
                try await check("Boolean("+root+")")
                try await run("var input=document.querySelector('.air-paint select');input.value='pointer';input.dispatchEvent(new Event('change',{bubbles:true}))")
                if connected {try await run(sync+".click()")}
                let requests=bridge.receipt.count
                try await tap(start,root)
                if connected {try await check("document.querySelector('.air-paint-sync-status').textContent==='Syncing to keyboard'")}
                for i in 0...9 {
                    let x=String(0.13+Double(i)*0.075)
                    try await run("var surface=document.querySelector('.air-paint-surface'),bounds=surface.getBoundingClientRect();surface.dispatchEvent(new PointerEvent('pointermove',{bubbles:true,clientX:bounds.left+bounds.width*"+x+",clientY:bounds.top+bounds.height*.45}))")
                    try await Task.sleep(nanoseconds:35_000_000)
                }
                if connected {
                    try await run(sync+".click()")
                    try await check("document.querySelector('.air-paint-sync-status').textContent!=='Syncing to keyboard'")
                }
                try await tap(done,root)
                try await tap(english ? "Preview animation":"预览动画",root)
                try await check("document.querySelector('.air-paint-state').textContent.includes('"+(english ? "Previewing":"正在预览")+"')")
                try await Task.sleep(nanoseconds:1_800_000_000)
                try await check(dark)
                try requirePaint(requests==bridge.receipt.count,"mouse practice opened the camera bridge")
                let out:[String:Any]=["overloadMessageAndPreviousClip":true,"studioAndLibraryControlsRemoved":true,"liveSyncWithCameraAndMouse":connected,"offlineSyncDisabled":!connected,"manualStopSeconds":sessionSeconds,"pointerPracticeWithoutCamera":true,"idleAfterFinishAndReplayDark":true,"stationaryHandAndJitterFade":true,"language":a[2],"simulatedUSB":connected,"input":"public camera footage through production Vision tracker","sourceFrames":files.count,"editorFrameSelection":true,"framesWithTip":count,"positionBins":occupied.count,"cameraOpened":false,"bridgedOperations":bridge.receipt]
                try JSONSerialization.data(withJSONObject:out,options:[.prettyPrinted,.sortedKeys]).write(to:URL(fileURLWithPath:a[5]))
                exit(0)
            } catch {
                let text=(try? await view.evaluateJavaScript("document.body.innerText.slice(-1000)")) as? String
                fputs(String(describing:error)+"\n"+(text ?? "")+"\n",stderr);exit(1)
            }
        }
        NSApp.run()
    }
}
