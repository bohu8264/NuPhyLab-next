import AppKit
import WebKit

// All model traffic terminates here; the test uses neither the network nor a Keychain account.
final class FixtureModel: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, let client,
              url.host == "lighting-model.invalid" || url.host == "api.deepseek.com" else { fatalError("Unexpected model destination") }
        guard let data = requestBody(), let body = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any] else {
            fatalError("Missing fixture request body")
        }
        let raw = ##"{"name":"Crimson","palette":["#FF0000"],"motion":"still"}"##
        let design = url.path == "/chat/completions" ? raw.replacingOccurrences(of:"Crimson",with:"朱砂红") : raw
        if url.host != "api.deepseek.com" {
            precondition(body["thinking"] == nil && body["response_format"] == nil)
        }
        let payload: [String:Any]
        switch url.path {
        case "/responses":
            payload = ["status":"completed","output":[["type":"message","role":"assistant","content":[["type":"output_text","text":design]]]]]
        case "/messages":
            payload = ["type":"message","role":"assistant","stop_reason":"end_turn","content":[["type":"text","text":design]]]
        default:
            let messages = body["messages"] as? [[String:Any]]
            let description = messages?.last?["content"] as? String
            let thinking = (body["thinking"] as? [String:String])?["type"]
            let format = (body["response_format"] as? [String:String])?["type"]
            let reason: String
            let content: String
            if thinking != "disabled" || format != "json_object" || body["max_tokens"] as? Int != 4096 {
                // Match the observed failure from a thinking response that consumes the old cap.
                reason = "length"
                content = ""
            } else if description == "truncated" {
                reason = "length"
                content = ##"{"palette":["#00"##
            } else if description == "blank-json" {
                reason = "stop"
                content = "   "
            } else if description == "一个小人在移动" {
                reason = "stop"
                content = ##"{"version":2,"name":"走动的小人","steps":[{"layers":[{"palette":["#FFFFFF"],"pixels":["..1..",".111.","..1..","..1..",".1.1."],"motion":"move"}]}]}"##
            } else if description == "粉色黄色绿色渐变移动" {
                reason = "stop"
                content = ##"{"version":2,"name":"三色渐变","steps":[{"layers":[{"palette":["#FF69B4","#FFFF00","#00FF00"],"pattern":"gradient"}]}]}"##
            } else if description == "纯白色渐变流动" {
                reason = "stop"
                content = ##"{"version":2,"name":"白色流动","steps":[{"layers":[{"palette":["#FFFFFF"]}]}]}"##
            } else if description == "左侧青紫渐变向右流动，右侧橙色呼吸，空格常亮 #FFFFFF" {
                reason = "stop"
                content = ##"{"version":2,"name":"分区动作","steps":[{"layers":[{"region":"left","palette":["#00CCDD","#7700CC"],"motion":"scroll"},{"region":"right","palette":["#FF9300"],"motion":"breathe"},{"keys":["Space"],"palette":["#FFFFFF"]}]}]}"##
            } else if description == "整把键盘亮 #2468AC" {
                reason = "stop"
                let system = messages?.first?["content"] as? String ?? ""
                content = system.contains("Previous attempt: Include every explicitly requested HEX color")
                    ? ##"{"version":2,"name":"指定蓝","steps":[{"layers":[{"palette":["#2468AC"]}]}]}"##
                    : design
            } else {
                reason = "stop"
                content = design
            }
            payload = ["choices":[["index":0,"finish_reason":reason,"message":["role":"assistant","content":content,"reasoning_content":"fixture"]]]]
        }
        client.urlProtocol(self,didReceive:HTTPURLResponse(url:url,statusCode:200,httpVersion:"HTTP/1.1",headerFields:["Content-Type":"application/json"])!,cacheStoragePolicy:.notAllowed)
        client.urlProtocol(self,didLoad:try! JSONSerialization.data(withJSONObject:payload))
        client.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}

    private func requestBody() -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var body = Data()
        var bytes = [UInt8](repeating:0,count:4096)
        while body.count < 64 * 1024 {
            let count = stream.read(&bytes,maxLength:bytes.count)
            if count < 0 { return nil }
            if count == 0 { return body }
            body.append(contentsOf:bytes.prefix(count))
        }
        return nil
    }
}

@MainActor final class FixtureBridge: NSObject, WKScriptMessageHandlerWithReply {
    let designer = LightingDesigner()
    var config: AIConfiguration?
    let english: Bool
    private(set) var sent = 0
    init(provider: AIProvider, english:Bool) {
        self.english = english
        let path = provider == .openAI ? "/responses" : provider == .anthropic ? "/messages" : "/chat/completions"
        config = provider == .deepSeek ? AIConfiguration(provider:.deepSeek,model:"deepseek-flash") :
            AIConfiguration(provider:provider,endpoint:"https://lighting-model.invalid"+path,model:"lab-qa-model")
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard message.frameInfo.isMainFrame, message.frameInfo.securityOrigin.host == "127.0.0.1", let body = message.body as? [String:Any] else {replyHandler(nil,"unexpected origin");return}
        designer.handle(body,english:english,configuration:{self.config},request:{config,prompt,images in
            guard images.isEmpty, config.maximumOutputTokens <= 4096, prompt.system?.contains("Available key codes:") == true,
                  prompt.system?.contains("KeyW@") == true,
                  prompt.system?.contains("Pixel canvas:") == true else {throw AIError.invalidOutputFormat}
            switch prompt.user {
            case "unreadable": return "invalid design"
            case "slow": try await Task.sleep(nanoseconds:7_000_000_000); throw AIError.timedOut
            case "rate-limited": throw AIError.rateLimited
            default:
                self.sent += 1
                return try await AIClient(protocolClasses:[FixtureModel.self]).send(configuration:config,prompt:prompt,images:images,apiKey:"synthetic-test-key")
            }
        },reply:replyHandler)
    }
}

@main struct LightingWindowCheck {
    @MainActor static func main() {
        let args=CommandLine.arguments
        guard args.count==6, let url=URL(string:args[1]), url.host=="127.0.0.1", let provider=AIProvider(rawValue:args[4]) else {exit(2)}
        _=NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        Task { @MainActor in
            let en=args[2]=="en", online=args[3]=="connected"
            let config=WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            let bridge=FixtureBridge(provider:provider,english:en)
            config.userContentController.addScriptMessageHandler(bridge,contentWorld:.page,name:"lightingDesign")
            let view=WKWebView(frame:NSRect(x:0,y:0,width:en ? 780 : 1080,height:760),configuration:config)
            let panel=NSPanel(contentRect:view.frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            panel.contentView=view;panel.ignoresMouseEvents=true
            panel.setFrameOrigin(NSPoint(x:-3400,y:-1400));panel.orderBack(nil)
            defer { panel.orderOut(nil) }
            func evaluate(_ script:String) async throws { _=try await view.evaluateJavaScript(script+";true") }
            func wait(_ expr:String) async throws {
                for _ in 0..<140 {
                    if (try? await view.evaluateJavaScript(expr)) as? Bool == true { return }
                    try await Task.sleep(nanoseconds:55_000_000)
                }
                throw NSError(domain:"Lighting QA",code:1,userInfo:[NSLocalizedDescriptionKey:expr])
            }
            func button(_ label:String,within:String="document") -> String {
                "Array.from("+within+".querySelectorAll('button')).find(b=>b.textContent.trim()==='"+label+"')"
            }
            func click(_ label:String,within:String="document") async throws {
                let b=button(label,within:within)
                try await wait("!!("+b+") && !("+b+").disabled")
                try await evaluate("("+b+").click()")
            }
            func prompt(_ text:String) async throws {
                try await evaluate("window.field=document.querySelector('#lighting-prompt');Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'value').set.call(field,'"+text+"');field.dispatchEvent(new Event('input',{bubbles:true}))")
            }
            do {
                view.load(URLRequest(url:url))
                try await wait("!!document.querySelector('[role=dialog] button')")
                try await click(en ? "Later" : "稍后")
                try await wait("!!document.querySelector('[data-voice-tab=ai-lighting]')")
                try await evaluate("document.querySelector('[data-voice-tab=ai-lighting]').click()")
                let deepSeek = provider == .deepSeek
                let model = deepSeek ? "deepseek-flash" : "lab-qa-model"
                try await wait("!!document.querySelector('#lighting-prompt') && document.body.innerText.includes('\(model)')")
                let gen=en ? "Generate lighting" : "生成灯效", save=en ? "Save artwork" : "保存作品"
                let workName = en ? "Crimson" : "朱砂红"
                let root="document.querySelector('.ai-lighting')"
                let dialog="document.querySelector('[role=dialog]')"
                let heading = "document.querySelector('.ai-lighting-heading h2').textContent"
                guard (try await view.evaluateJavaScript("("+button(gen,within:root)+").disabled")) as? Bool == true else {throw AIError.invalidOutputFormat}
                if deepSeek {
                    try await prompt("一个小人在移动")
                    try await click(gen,within:root)
                    try await wait("\(heading)==='走动的小人' && document.querySelectorAll('.ai-lighting .key[aria-label$=\"#ffffff\"]').length===8")
                    try await prompt("粉色黄色绿色渐变移动")
                    try await click(gen,within:root)
                    try await wait("\(heading)==='三色渐变'")
                    try await prompt("纯白色渐变流动")
                    try await click(gen,within:root)
                    try await wait("\(heading)==='白色流动'")
                    try await prompt("左侧青紫渐变向右流动，右侧橙色呼吸，空格常亮 #FFFFFF")
                    try await click(gen,within:root)
                    try await wait("\(heading)==='分区动作' && !!document.querySelector('.ai-lighting .key[aria-label=\"Space #ffffff\"]')")
                    try await prompt("整把键盘亮 #2468AC")
                    try await click(gen,within:root)
                    try await wait("document.querySelector('.ai-lighting-compose [role=alert]')?.textContent.includes('指定色号') && \(heading)==='分区动作'")
                    try await click(gen,within:root)
                    try await wait("\(heading)==='指定蓝' && document.querySelectorAll('.ai-lighting .key[aria-label$=\"#2468ac\"]').length>60")
                }
                try await prompt(en ? "Make every key solid red" : "让整把键盘常亮红色")
                try await click(gen,within:root)
                try await wait("document.querySelector('.ai-lighting-heading h2')?.textContent==='\(workName)' && document.querySelectorAll('.ai-lighting .key[aria-label$=\"#ff0000\"]').length>60")
                if online {
                    try await wait("document.querySelector('.ai-lighting [role=status]').textContent.includes('"+(en ? "Sent to keyboard" : "已发送到键盘")+"')")
                } else {
                    // Count actual drawn keys, not reserved hardware slots. Ensure every
                    // model can preview a generated design with no USB connection.
                    let expected = [("air75-v3",83),("kick75",80),("node75-lp",84),("node75-hp",82),
                                    ("air65-v3",67),("air100-v3",98),("node100-lp",103),
                                    ("air75-v3-iso",84),("air75-v3-jis",87),("node100-hp",109)]
                    try await wait("document.querySelector('.ai-lighting select')?.options.length===\(expected.count)")
                    for (model, count) in expected {
                        try await evaluate("window.sel=document.querySelector('.ai-lighting select');sel.value='\(model)';sel.dispatchEvent(new Event('change',{bubbles:true}))")
                        try await wait("!!document.querySelector('.ai-lighting .model-keyboard.\(model)') && document.querySelectorAll('.ai-lighting .key[aria-label$=\"#ff0000\"]').length===\(count)")
                    }
                }
                try await wait("document.querySelector('.ai-lighting .model-keyboard').getBoundingClientRect().right<=innerWidth")
                if args[5] != "-" {
                    let snap=try await view.takeSnapshot(configuration:nil)
                    guard let tiff=snap.tiffRepresentation, let png=NSBitmapImageRep(data:tiff)?.representation(using:.png,properties:[:]) else {throw AIError.invalidResponse}
                    try png.write(to:URL(fileURLWithPath:args[5]))
                }
                var failures = ["unreadable","rate-limited"]
                if deepSeek { failures += ["truncated","blank-json"] }
                for bad in failures {
                    try await prompt(bad);try await click(gen,within:root)
                    let alert = "document.querySelector('.ai-lighting-compose [role=alert]')"
                    try await wait("!!\(alert) && document.querySelector('.ai-lighting-heading h2').textContent==='\(workName)'")
                    if bad == "truncated" { try await wait("\(alert).textContent.includes('生成完整灯效')") }
                    if bad == "blank-json" { try await wait("\(alert).textContent.includes('没有返回灯效')") }
                    try await wait("\(alert).getBoundingClientRect().bottom < innerHeight")
                }
                try await prompt("slow");try await click(gen,within:root);try await click(en ? "Cancel" : "取消",within:root)
                try await wait("document.querySelector('#lighting-prompt').disabled===false")
                try await click(save,within:root)
                try await wait("!!document.querySelector('[role=dialog] input')")
                try await evaluate("window.inp=document.querySelector('[role=dialog] input');Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(inp,'My custom red');inp.dispatchEvent(new Event('input',{bubbles:true}))")
                try await click(save,within:dialog)
                try await click(en ? "View in Library" : "在作品库查看",within:root)
                try await wait("!!document.querySelector('.lab-library-item h3') && document.body.innerText.includes('My custom red')")
                try await evaluate("document.querySelector('.lab-library-menu button').click()")
                try await click(en ? "Rename" : "重命名",within:"document.querySelector('[role=menu]')")
                try await wait("!!document.querySelector('[role=dialog] input')")
                try await evaluate("window.inp=document.querySelector('[role=dialog] input');Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(inp,'Renamed red');inp.dispatchEvent(new Event('input',{bubbles:true}))")
                try await click(en ? "Save name" : "保存名称",within:dialog)
                try await wait("document.querySelector('.lab-library-item h3')?.textContent==='Renamed red'")
                guard bridge.sent == (deepSeek ? 9 : 1) else {throw AIError.invalidResponse}
                print("PASS",args[2],args[3],provider.rawValue,"preview, error retention, cancellation, custom name, library")
                exit(0)
            } catch {
                let state=(try? await view.evaluateJavaScript("document.body.innerText.slice(-1450)")) as? String
                fputs("\(error.localizedDescription)\n\(state ?? "")\n",stderr);exit(1)
            }
        }
        NSApp.run()
    }
}
