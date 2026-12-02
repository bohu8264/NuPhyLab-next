import AppKit
import Carbon
import WebKit
import Foundation

final class DeckProviderFixture:URLProtocol {
    static var text="{}",status=200,offline=false
    override class func canInit(with request:URLRequest)->Bool { true }
    override class func canonicalRequest(for request:URLRequest)->URLRequest { request }
    override func stopLoading(){}
    override func startLoading(){
        guard !Self.offline,let url=request.url else { client?.urlProtocol(self,didFailWithError:URLError(.notConnectedToInternet));return }
        let body:[String:Any]
        if url.path.hasSuffix("/messages") {
            body=["type":"message","role":"assistant","stop_reason":"end_turn","content":[["type":"text","text":Self.text]]]
        } else if url.path.hasSuffix("/responses") {
            body=["status":"completed","output":[["type":"message","role":"assistant","content":[["type":"output_text","text":Self.text]]]]]
        } else {
            body=["choices":[["finish_reason":"stop","message":["role":"assistant","content":Self.text]]]]
        }
        let reply=HTTPURLResponse(url:url,statusCode:Self.status,httpVersion:"HTTP/1.1",headerFields:["Content-Type":"application/json"])!
        client?.urlProtocol(self,didReceive:reply,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:try! JSONSerialization.data(withJSONObject:body))
        client?.urlProtocolDidFinishLoading(self)
    }
}
@main @MainActor struct ControlDeckChecks {
    static var records:[[String:String]]=[]
    struct Failure:LocalizedError { let label:String; var errorDescription:String?{label} }
    static func check(_ condition:@autoclosure () throws->Bool,_ label:String,_ detail:String="") throws {
        guard try condition() else { throw Failure(label:label) }
        records.append(["check":label,"actual":detail.isEmpty ? "matched":detail,"result":"pass"])
    }
    static func rpc(_ deck:ControlDeck,_ op:String,_ fields:[String:Any]=[:]) async throws -> [String:Any] {
        var body=fields; body["op"]=op;if body["revision"]==nil {body["revision"]=deck.store?.file.revision ?? 0}
        return try await withCheckedThrowingContinuation { cont in
            deck.handle(body){ value,error in
                if let error { cont.resume(throwing:Failure(label:error)) }
                else { cont.resume(returning:value as? [String:Any] ?? [:]) }
            }
        }
    }
    static func main() async {
        _=NSApplication.shared; NSApp.setActivationPolicy(.accessory)
        do {
            if CommandLine.arguments.count==5 && CommandLine.arguments[1]=="web" {
                try await DeckWebCheck.run(url:URL(string:CommandLine.arguments[2])!,language:CommandLine.arguments[3],directory:URL(fileURLWithPath:CommandLine.arguments[4]))
            } else if CommandLine.arguments.count==4 && ["live-model","live-complex"].contains(CommandLine.arguments[1]) {
                try await LiveModelCheck.run(preferences:URL(fileURLWithPath:CommandLine.arguments[2]),output:URL(fileURLWithPath:CommandLine.arguments[3]),advanced:CommandLine.arguments[1]=="live-complex")
            } else if CommandLine.arguments.count==4 && CommandLine.arguments[1]=="foreground" {
                try await FrontmostCheck.run(appURL:URL(fileURLWithPath:CommandLine.arguments[2]),directory:URL(fileURLWithPath:CommandLine.arguments[3]))
            } else { try await run() }
            let data=try JSONSerialization.data(withJSONObject:records,options:[.prettyPrinted,.sortedKeys])
            if let file=ProcessInfo.processInfo.environment["DECK_CHECK_REPORT"] { try data.write(to:URL(fileURLWithPath:file),options:.atomic) }
            print("Control Deck: \(records.count) checks passed.")
        } catch { fputs("Control Deck QA failed after \(records.count) checks: \(error.localizedDescription)\n",stderr);exit(1) }
    }
    static func run() async throws {
        // Exercise AppKit from our own ordinary foreground window. An unrelated
        // password field can legitimately enable secure input at any time.
        let previous=NSWorkspace.shared.frontmostApplication
        NSApp.setActivationPolicy(.regular)
        let testWindow=NSWindow(contentRect:NSRect(x:80,y:90,width:330,height:105),styleMask:[.titled],backing:.buffered,defer:false)
        testWindow.title="NuPhy Lab · Control Deck QA";testWindow.isReleasedWhenClosed=false
        testWindow.contentView=NSView();testWindow.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
        defer {
            let stillOurs=NSWorkspace.shared.frontmostApplication?.processIdentifier==ProcessInfo.processInfo.processIdentifier
            testWindow.orderOut(nil)
            if stillOurs,let previous,previous.bundleIdentifier?.lowercased().contains("wechat") != true {_=previous.activate(options:[])}
        }
        for _ in 0..<140 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier==ProcessInfo.processInfo.processIdentifier && !IsSecureEventInputEnabled(){break}
            try await Task.sleep(for:.milliseconds(40))
        }
        guard !IsSecureEventInputEnabled() else { throw Failure(label:"System secure input is active; interactive deck actions are intentionally blocked.") }
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent("control-deck-"+UUID().uuidString)
        let suite="test.nuphylab.deck."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
        let deck=ControlDeck(directory:dir,defaults:defaults,systemInput:false)
        defer {deck.setAdded(false);defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:dir)}
        deck.english=true;deck.setAdded(true)
        try check(!deck.enabled && deck.config.cards.count==6,"Opt-in starts with six unbound cards")
        func edit(_ edits:[[String:Any]],_ review:Bool=false) async throws { _=try await rpc(deck,"edit",["edits":edits,"review":review]) }
        func confirm() async throws {try check(deck.pending != nil,"A confirmation is required");_=try await rpc(deck,"confirm",["id":deck.pending!.id])}
        func expectFailure(_ label:String,_ block:() async throws->Void) async throws {
            let saved=deck.config,revision=deck.store!.file.revision
            do { try await block() } catch {
                try check(deck.config==saved && deck.store!.file.revision==revision,label,error.localizedDescription);return
            }
            throw Failure(label:label+" unexpectedly succeeded")
        }
        func card(_ id:String,_ action:String,_ key:String)->[String:Any] { ["kind":"card","id":id,"action":action,"key":key] }
        func ai(_ words:String,_ edits:[[String:Any]],_ recommended:Bool=false) async throws {
            let body:[String:Any]=["recommended":recommended,"edits":edits]
            DeckProviderFixture.text=String(decoding:try JSONSerialization.data(withJSONObject:body),as:UTF8.self)
            _=try await rpc(deck,"ask",["prompt":words])
        }
        func undo(_ history:String) async throws {
            _=try await rpc(deck,"undo",["id":history]);if deck.pending != nil {try await confirm()}
        }
        func key(_ name:String,_ expected:String?) async throws {
            guard let binding=DeckBinding.parse(name) else { throw Failure(label:"unparseable fixture key "+name) }
            let actual=deck.route(binding)
            try check(actual==expected,"Input route "+name,"expected "+(expected ?? "pass through")+", got "+(actual ?? "pass through"))
        }
        func settle(until test:()->Bool) async throws {
            for _ in 0..<100 {if test(){return};try await Task.sleep(for:.milliseconds(20))}
        }
        var model:AIConfiguration?=nil
        deck.configuration={model}
        var requests=0
        let client=AIClient(protocolClasses:[DeckProviderFixture.self])
        let transport: (AIConfiguration,AIRequestPrompt,[AIImageAttachment]) async throws ->String={ conf,prompt,images in
            requests+=1;return try await client.send(configuration:conf,prompt:prompt,images:images,apiKey:"fixture-only")
        }
        deck.request=transport
        _=try await rpc(deck,"enable",["value":true])
        await try expectFailure("Missing model leaves the configuration intact"){ _=try await rpc(deck,"ask",["prompt":"Test"]) }
        let voiceSamples=["把截图放在 F8","F9 打开 Codex","Command Shift Y 打开剪贴板","F10 静音，F11 调音量","F8 截图，哦不对，改成语音输入","可能是 F十八，先确认一下"]
        for (i,sample) in voiceSamples.enumerated() {
            let token=UUID(),before=deck.config
            deck.recording=true;deck.voiceGeneration=token
            deck.acceptVoiceResult(token,i.isMultiple(of:2) ? .final(sample):.partial(sample))
            try check(deck.transcript==sample && !deck.recording && deck.config==before,"Reviewed transcript \(i+1) requires deliberate submission",sample)
        }
        let cancelledToken=UUID()
        deck.recording=true;deck.voiceGeneration=cancelledToken
        _=try await rpc(deck,"cancelVoice")
        deck.acceptVoiceResult(cancelledToken,.final("late F19"))
        try check(deck.transcript.isEmpty && !deck.recording,"Cancelling discards late speech callbacks")
        try await edit([card("hot-panel","panel","Command+Shift+Y")])
        try await key("Command+Shift+Y","hot-panel")
        let b=DeckBinding.parse("Command+Shift+Y")!
        func input(_ kind:VoiceHotkeyEventKind,_ b:DeckBinding,_ flags:UInt64?=nil,_ isRepeat:Bool=false)->Bool {
            deck.input.observe(.init(kind:kind,keyCode:b.mouse ?? b.code,flags:flags ?? b.mods,isRepeat:isRepeat),allowed:deck.active)
        }
        try check(input(.down,b),"Physical chord event is claimed")
        try check(input(.up,b),"Matching key up is claimed")
        try await settle {deck.overlay.visible && deck.runTask==nil}
        try check(deck.overlay.visible,"Dispatched chord opens actual NSPanel")
        try check(deck.overlay.items.contains {$0.id=="hot-panel"},"Panel reads edited configuration")
        deck.overlay.hide()
        // Closing the keyboard-navigable AppKit window asynchronously returns focus to the previous process.
        try await Task.sleep(for:.milliseconds(300))
        try await edit([card("side","notch","Mouse4")])
        let side=DeckBinding.parse("Mouse4")!
        var sideDispatches=0
        let dispatch=deck.input.fire
        deck.input.fire={id in if id=="side"{sideDispatches+=1};dispatch(id)}
        try check(input(.mouseDown,side) && input(.mouseUp,side),"Side button down and up")
        try await settle {deck.overlay.visible && deck.overlay.notch && deck.runTask==nil}
        if !deck.overlay.visible || !deck.overlay.notch || !deck.overlay.items.contains(where:{$0.id=="mic"}) {
            let state="dispatch=\(sideDispatches) visible=\(deck.overlay.visible) notch=\(deck.overlay.notch) route=\(deck.route(side) ?? "-") secure=\(IsSecureEventInputEnabled())"
            throw Failure(label:state+" notice="+deck.notice+" items="+deck.overlay.items.map(\.id).joined(separator:","))
        }
        try check(deck.overlay.visible && deck.overlay.notch && deck.overlay.items.contains{$0.id=="mic"},"Side button opens actual notch surface")
        deck.overlay.setExpanded(true);try check(deck.overlay.items.contains{$0.id=="hot-panel"},"Expanded notch shares all current scene cards")
        deck.overlay.hide()
        _=try await rpc(deck,"enable",["value":false]);try check(!input(.down,b) && !input(.up,b),"Disabling releases original input")
        _=try await rpc(deck,"enable",["value":true])
        for provider in [AIProvider.deepSeek,.openAI,.anthropic] {
            model=AIConfiguration(provider:provider,model:"test-model")
            let id="binding-"+provider.rawValue
            let prompt="把 F18 设置成截图"
            try await ai(prompt,[card(id,"screenshot","F18")])
            try check(deck.config.cards[id]?.binding==DeckBinding.parse("F18") && deck.pending==nil,"Actual \(provider.rawValue) envelope → committed F18 screenshot")
            try await key("F18",id)
            let n=requests,revision=deck.store!.file.revision
            _=try await rpc(deck,"ask",["prompt":prompt])
            try check(n==requests && revision==deck.store!.file.revision,"Duplicate request is idempotent for "+provider.rawValue)
            try await undo(deck.store!.file.history.last!.id)
            try check(deck.config.cards[id]==nil,"Undo removes only "+id)
        }
        let pair=[card("first","screenshot","F17"),card("second","mic","F18")]
        try await ai("F17 设置成截图，F18 设置成麦克风静音",pair)
        try await key("F17","first");try await key("F18","second")
        let history=deck.store!.file.history.last!.id
        for words in ["把刚才的 F17 和 F18 互换一下。","Swap F17 and F18","帮我把刚才设置的两个功能交换一下"] {
            DeckProviderFixture.text = #"{"operation":"undo","history":"last"}"#
            _=try await rpc(deck,"ask",["prompt":words])
            try check(deck.pending?.config.cards["first"]?.binding==DeckBinding.parse("F18") && deck.pending?.config.cards["second"]?.binding==DeckBinding.parse("F17") && deck.config.cards["first"]?.binding==DeckBinding.parse("F17"),"An explicit exchange previews only the two exact owners",words)
            _=try await rpc(deck,"discard")
        }
        try check(DeckAIValidation.explicitExchange("不要交换 F17 和 F18",file:deck.store!.file)==nil,"A negated exchange never triggers the exact exchange resolver")
        try await edit([["kind":"card","id":"first","notch":"fixed"],["kind":"card","id":"second","notch":"fixed"]],true)
        try await confirm()
        try check(deck.config.cards["first"]?.notch=="fixed" && deck.config.cards["second"]?.notch=="fixed","Both notch placements committed in one revision")
        try await undo(deck.store!.file.history.last!.id)
        try await edit([["kind":"card","id":"outside","action":"volumeUp","name":"Later edit"]])
        try await undo(history)
        try check(deck.config.cards["outside"]?.name=="Later edit" && deck.config.cards["first"]==nil && deck.config.cards["second"]==nil,"Batch undo protects later manual additions")
        try await expectFailure("Omitted item in a batch causes zero writes") {try await ai("F17 设置成截图，F18 设置成麦克风静音",[pair[0]])}
        try await ai("帮我安排两个常用功能",pair,true)
        try check(deck.config.cards["first"]==nil && (deck.pending?.rows.count ?? 0)==2,"Recommendations preview every card before saving")
        _=try await rpc(deck,"discard");try check(deck.pending==nil && deck.config.cards["first"]==nil,"Discard preserves bindings")
        try await edit([pair[0]])
        try await edit([card("challenger","settings","F17")])
        try check(deck.config.cards["challenger"]==nil && deck.pending?.warnings.isEmpty==false,"Old owner is named before overwrite")
        try await confirm();try await key("F17","challenger")
        let changed=deck.store!.file.history.last!.id
        try await undo(changed);try await key("F17","first")
        try await ai("F17 打开设置，哦不对，改为麦克风静音",[card("first","mic","F17")])
        try check(deck.pending != nil && deck.config.cards["first"]?.action=="screenshot","Spoken correction and replacement remain reviewable")
        try await confirm();try check(deck.config.cards["first"]?.action=="mic","Confirmed correction written")
        try await expectFailure("Duplicate keys in a batch") { try await edit([card("x","settings","F19"),card("y","screenshot","F19")]) }
        try await expectFailure("macOS reserved shortcut") {try await edit([card("reserved","settings","Command+Q")])}
        try await expectFailure("Unknown key") {try await edit([card("unknown","settings","MoonKey")])}
        try await expectFailure("Unlearned physical knob") {try await ai("绑到旋钮左转",[card("bright","brightnessDown","knobLeft")])}
        try await expectFailure("App not installed") {try await edit([["kind":"card","id":"no-app","action":"app","argument":"org.invalid.uninstalled"]])}
        try await expectFailure("Unsupported action") {try await edit([card("fake","pretend-dpi","F19")])}
        try await expectFailure("Unsafe URL scheme") {try await edit([["kind":"card","id":"url","action":"web","argument":"file:///tmp/nope"]])}
        try await edit([card("letter","settings","Q")])
        try check(deck.pending?.warnings.contains(where:{$0.contains("typing")})==true && deck.config.cards["letter"]==nil,"Plain Q requires explicit typing warning")
        _=try await rpc(deck,"discard")
        let v=DeckBinding.parse("F20")!;deck.recorded=v
        try await edit([["kind":"input","id":"knobLeft","key":"@recorded"]]);try await edit([card("learned","brightnessDown","knobLeft")])
        try check(deck.config.cards["learned"]?.binding==v,"Distinct recorded knob input persisted")
        let p=DeckPlanner(english:true,conflict:{_ in nil},targetIssue:{_,_ in nil})
        var finder=card("find","center","F19");finder["scope"]="app";finder["application"]="com.apple.finder"
        var other=finder;other["id"]="text";other["application"]="com.apple.TextEdit"
        let different=try p.preview([finder,other].map {try DeckCodec.decode(DeckEdit.self,$0)},in:DeckFile(),source:"Manual")
        try check(different.config.matches(different.config.cards["find"]!,app:"com.apple.finder",scene:"default",panel:false) && !different.config.matches(different.config.cards["text"]!,app:"com.apple.finder",scene:"default",panel:false),"Same F19 in independent app scopes")
        try await edit([["kind":"scene","id":"design","name":"Design","apps":["com.apple.finder"],"mode":"continuous","columns":4],
                        ["kind":"card","id":"design-group","action":"group","scene":"design"],
                        ["kind":"card","id":"design-tool","action":"screenshot","scope":"scene","scene":"design","group":"design-group","notch":"scene"]],true)
        try await confirm();try check(deck.config.active("com.apple.finder")=="design" && deck.config.active("com.example.other")=="default","App switch and return to default")
        try await edit([["kind":"setting","id":"selected","value":"design"],["kind":"setting","id":"locked","value":"true"]])
        try check(deck.activeScene=="design","Manual scene lock")
        deck.overlay.display(notch:true);try check(deck.overlay.items.contains{$0.id=="design-tool"},"Dynamic notch follows scene")
        try await edit([["kind":"setting","id":"dynamicNotch","value":"false"]])
        try check(!deck.overlay.items.contains{$0.id=="design-tool"} && deck.overlay.items.contains{$0.id=="mic"},"Notch fixed mode excludes scene cards")
        deck.overlay.hide()
        let seq:[String:Any]=["kind":"card","id":"seq","action":"sequence","steps":[["action":"assistant"],["action":"keyboard","wait":40],["action":"assistant","wait":90]]]
        try await edit([seq])
        var executed=[String]()
        deck.labRun={ a,_ in executed.append(a);if a=="keyboard" {throw DeckFault.unavailable};return "fixture invocation" }
        _=try await rpc(deck,"run",["id":"seq"]);try await Task.sleep(for:.milliseconds(170))
        try check(executed==["assistant","keyboard"] && deck.error,"Sequence stops after error")
        var cont=seq;cont["steps"]=[["action":"assistant"],["action":"keyboard","continueOnError":true],["action":"assistant"]]
        try await edit([cont]);executed=[];_=try await rpc(deck,"run",["id":"seq"]);try await Task.sleep(for:.milliseconds(100))
        try check(executed==["assistant","keyboard","assistant"] && deck.error,"Continue-on-error tracks partial failure")
        var wait=seq;wait["steps"]=[["action":"assistant","wait":650]]
        try await edit([wait]);executed=[];_=try await rpc(deck,"run",["id":"seq"]);_=try await rpc(deck,"cancelRun");try await Task.sleep(for:.milliseconds(700))
        try check(executed.isEmpty,"Cancelled delayed step never executed")
        for status in [401,429,500] {
            DeckProviderFixture.status=status
            try await expectFailure("HTTP \(status) keeps current configuration") {_=try await rpc(deck,"ask",["prompt":"network \(status)"])}
        }
        DeckProviderFixture.status=200;DeckProviderFixture.offline=true
        try await expectFailure("Offline") {_=try await rpc(deck,"ask",["prompt":"offline"])}
        DeckProviderFixture.offline=false;DeckProviderFixture.text="not-json"
        try await expectFailure("Malformed output") {_=try await rpc(deck,"ask",["prompt":"bad json"])}
        try await expectFailure("Unknown model edit fields") {try await ai("extra",[["kind":"card","id":"outside","action":"settings","arbitrary":true]])}
        deck.request={ _,_,_ in try await Task.sleep(for:.milliseconds(200)); return #"{"edits":[{"kind":"card","id":"late","action":"panel"}]}"# }
        let pending=Task {try await rpc(deck,"ask",["prompt":"later"])};try await Task.sleep(for:.milliseconds(30));_=try await rpc(deck,"cancelAI")
        _=try? await pending.value;try check(deck.pending==nil && deck.config.cards["late"]==nil,"Cancelled request cannot write")
        let changedModel=Task {try await rpc(deck,"ask",["prompt":"changed model"])};try await Task.sleep(for:.milliseconds(30));model=AIConfiguration(provider:.openAI,model:"different")
        _=try? await changedModel.value;try check(deck.pending==nil && deck.config.cards["late"]==nil,"Model change invalidates in-flight plan")
        let baseline=try DeckStore(url:deck.store!.url)
        var shared=deck.config
        shared.cards["shared-setup"]=DeckCard(action:"settings")
        let sharedObject:[String:Any]=["version":1,"config":try DeckCodec.object(shared)]
        let sharedJSON=String(decoding:try JSONSerialization.data(withJSONObject:sharedObject),as:UTF8.self)
        _=try await rpc(deck,"pasteConfig",["text":sharedJSON])
        try check(deck.pending?.config.cards["shared-setup"] != nil && deck.config.cards["shared-setup"]==nil,"Shared setup is previewed before changing any binding")
        _=try await rpc(deck,"discard")
        try await expectFailure("Invalid shared setup cannot replace user data") { _=try await rpc(deck,"pasteConfig",["text":"{}"]) }
        try check(baseline.file.config==deck.config && !baseline.file.history.isEmpty,"Restart loads exact configuration and undo history")
        let stale=try p.preview([DeckEdit(kind:"card",id:"stale",action:"panel")],in:baseline.file,source:"Manual")
        try await edit([["kind":"card","id":"later","action":"panel"]])
        do {try baseline.commit(stale);throw Failure(label:"stale store unexpectedly wrote")}catch is DeckFault{}
        try check(try DeckStore(url:deck.store!.url).file.config==deck.config,"Stale writer cannot overwrite newer changes")
        _=try await rpc(deck,"backup");try check(deck.pending != nil,"Restoring backup previews changes first")
        _=try await rpc(deck,"discard")
        deck.setAdded(false);try check(!deck.enabled && deck.route(b)==nil,"Removing feature releases bindings")
        deck.setAdded(true);try check(!deck.enabled && deck.config==((try? DeckStore(url:deck.store!.url).file.config) ?? .initial),"Re-add keeps configuration and stays off")
    }
}
