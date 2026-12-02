import AppKit
import Carbon

@MainActor enum FrontmostCheck {
    static func run(appURL:URL,directory:URL) async throws {
        let report=directory.appendingPathComponent("foreground.json")
        var results=[String:String]()
        func save() throws {try JSONSerialization.data(withJSONObject:results,options:[.prettyPrinted,.sortedKeys]).write(to:report,options:.atomic)}
        guard let bundle=Bundle(url:appURL),bundle.bundleIdentifier=="org.nuphylab.deck-qa-target",let executable=bundle.executableURL else {throw DeckFault.invalid}
        let root=directory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        let suite="test.nuphylab.deck."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
        let deck=ControlDeck(directory:root.appendingPathComponent("config"),defaults:defaults)
        defer {deck.setAdded(false);defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:root)}
        let before=NSWorkspace.shared.frontmostApplication
        let options=NSWorkspace.OpenConfiguration();options.arguments=["--deck-qa-root",root.path];options.createsNewApplicationInstance=true
        let target=try await NSWorkspace.shared.openApplication(at:appURL,configuration:options)
        defer {
            target.terminate()
            if NSWorkspace.shared.frontmostApplication?.processIdentifier==target.processIdentifier,
               let before,before.bundleIdentifier?.lowercased().contains("wechat") != true { _=before.activate(options:[]) }
        }
        func wait(_ test:()->Bool) async throws->Bool {
            for _ in 0..<80 {if test(){return true};try await Task.sleep(for:.milliseconds(40))}
            return test()
        }
        guard try await wait({FileManager.default.fileExists(atPath:root.appendingPathComponent("ready").path)}) else {throw DeckFault("测试窗口未启动。","Foreground target did not signal readiness.")}
        _=target.activate(options:[.activateAllWindows])
        guard try await wait({NSWorkspace.shared.frontmostApplication?.processIdentifier==target.processIdentifier}) else {throw DeckFault("测试窗口未获得前台焦点。","The private fixture did not acquire focus.")}
        deck.english=true;deck.setAdded(true)
        var called=0
        deck.labRun={action,_ in guard action=="keyboard" else {throw DeckFault.invalid};called+=1;return "Test action received"}
        _=try await ControlDeckChecks.rpc(deck,"enable",["value":true])
        _=try await ControlDeckChecks.rpc(deck,"edit",["edits":[["kind":"scene","id":"fixture","name":"QA","apps":["org.nuphylab.deck-qa-target"]],["kind":"card","id":"real-key","action":"keyboard","key":"Control+Option+F18","scope":"app","application":"org.nuphylab.deck-qa-target"]]])
        if let review=deck.pending {_=try await ControlDeckChecks.rpc(deck,"confirm",["id":review.id])}
        _=target.activate(options:[.activateAllWindows])
        guard try await wait({deck.activeScene=="fixture"}) else {
            results["configuredScope"]=String(deck.config.scenes["fixture"]?.apps.contains("org.nuphylab.deck-qa-target")==true)
            results["targetFrontmost"]=String(NSWorkspace.shared.frontmostApplication?.processIdentifier==target.processIdentifier)
            results["derivedBundleMatches"]=String(deck.externalBundle=="org.nuphylab.deck-qa-target")
            try save();throw DeckFault("测试场景未切换。","The scoped scene did not activate. Check the foreground report.")
        }
        if let (_,_,v)=DeckAudio.volume(false),let s=deck.snapshot()["states"] as? [String:String] {
            results["realSystemVolume"]=String(s["volumeUp"]==String(Int((v*100).rounded()))+"%")
        }
        results["frontmostAppScene"]="passed with independent AppKit application"
        results["accessibility"]=String(AXIsProcessTrusted())
        if !deck.input.ready || !CGPreflightPostEventAccess() {
            results["physicalEventPath"]="pending macOS Accessibility / post-event permission for isolated test tools"
            try save();return
        }
        func emit() throws {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier==target.processIdentifier,!IsSecureEventInputEnabled() else {throw DeckFault("测试窗口失去焦点或系统正在安全输入。","Focus or secure input prevented the isolated event check.")}
            let p=Process();p.executableURL=executable;p.arguments=["emit",String(target.processIdentifier)]
            try p.run()
        }
        try emit()
        guard try await wait({called==1}),!FileManager.default.fileExists(atPath:root.appendingPathComponent("passed").path) else {throw DeckFault("快捷键触发检查未通过。","Global event tap did not claim the test chord.")}
        results["physicalEventPath"]="CGEvent from separate process intercepted by production tap, exactly one dispatch, target did not receive F18"
        _=try await ControlDeckChecks.rpc(deck,"edit",["edits":[["kind":"card","id":"real-key","key":""]]])
        if let pending=deck.pending {_=try await ControlDeckChecks.rpc(deck,"confirm",["id":pending.id])}
        try emit()
        guard try await wait({FileManager.default.fileExists(atPath:root.appendingPathComponent("passed").path)}),called==1 else {throw DeckFault("解除绑定后未收到原始事件。","Test target did not receive the original unbound key.")}
        results["afterUnbind"]="same foreground target received F18; no second action"
        try await deck.system.openApp("com.apple.finder")
        guard try await wait({NSWorkspace.shared.frontmostApplication?.bundleIdentifier=="com.apple.finder" && deck.activeScene=="default"}) else {
            try save();throw DeckFault("Finder 场景未恢复。","Finder did not return to the default scene.")
        }
        results["finder"]="opening actual Finder restored the default scene"
        _=target.activate(options:[.activateAllWindows])
        try save()
    }
}
