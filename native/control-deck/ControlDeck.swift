import AppKit
import Carbon
import UniformTypeIdentifiers

@MainActor final class ControlDeck {
    typealias Reply = (Any?,String?)->Void
    let directory:URL, defaults:UserDefaults
    let systemInput:Bool
    let keyLights=DeckLightFeed()
    let input=DeckInput(), recorder=VoiceHotkey(), system=DeckSystem(), speech=LocalVoiceCapture()
    lazy var overlay=DeckOverlay(owner:self)
    private(set) var store:DeckStore?, loadError:String?
    var added=false, session=true, english=false
    var allowed:()->Bool = { true }
    var targetAllowed:(String)->Bool = { _ in true }
    var externalConflict:(DeckBinding)->String? = { _ in nil }
    var labIssue:(String,String)->String? = { _,_ in nil }
    var labRun:((String,String) async throws -> String?)?
    var labStatus:()->[String:String] = { [:] }
    var commands:()->[[String:String]] = { [] }
    var labFeatures:()->[String] = { [] }
    var lightingOptions:()->[[String:String]] = { [] }
    var configuration:()->AIConfiguration? = { nil }
    var request:((AIConfiguration,AIRequestPrompt,[AIImageAttachment]) async throws -> String)?
    var navigate:(String)->Void = { _ in }
    var activity:()->Void = {}
    var pending:DeckPreview?, pendingModel:String?
    var lastRows:[String]=[], notice="", error=false
    private(set) var recent:[String]
    var englishName:String { english ? "Control Deck":"控制台" }
    var config:DeckConfig { store?.file.config ?? .initial }
    var enabled:Bool { added && defaults.bool(forKey:"NuPhyLab.controlDeck.enabled") }
    var active:Bool { enabled && session && store != nil }
    var busyInput:Bool { recordReply != nil || recording }
    var target:NSRunningApplication? {
        let app=NSWorkspace.shared.frontmostApplication
        return app?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? lastApp : app
    }
    var externalBundle:String { target?.bundleIdentifier ?? "" }
    var activeScene:String { config.active(externalBundle) }
    var planner:DeckPlanner { DeckPlanner(english:english,conflict:externalConflict,targetIssue:{ [weak self] a,v in self?.argumentIssue(a,v) }) }
    var modelIdentity:String? {
        guard let c=configuration(),let account=try? c.credentialAccount(), !c.model.isEmpty else { return nil }
        return account+"|"+c.model
    }
    var recorded:DeckBinding?, recordReply:Reply?
    var recording=false, transcript="", voiceGeneration:UUID?
    var aiTask:Task<Void,Never>?, aiID:UUID?, conversation:[String]=[]
    var runTask:Task<Void,Never>?, runID:UUID?, runLog:[String]=[]
    var shortcutNames:[String]=[]
    var learnedNames:[String:DeckBinding] { config.inputs ?? [:] }
    var mediaState:String?, mediaTask:Task<Void,Never>?
    private(set) var coverID="", coverData:Data?, coverImage:NSImage?
    private var mediaGeneration=UUID()
    private var lastApp:NSRunningApplication?, observer:NSObjectProtocol?
    init(directory:URL,defaults:UserDefaults = .standard,systemInput:Bool=true) {
        self.directory=directory; self.defaults=defaults; self.systemInput=systemInput
        recent=defaults.stringArray(forKey:"NuPhyLab.controlDeck.recent") ?? []
        system.defaults=defaults
        input.route={ [weak self] key in self?.route(key) }
        input.canHandle={ [weak self] in
            guard let self else { return false }
            return active && !busyInput && !IsSecureEventInputEnabled()
        }
        input.fire={ [weak self] id in self?.execute(id) }
        recorder.onRecordingCancelled={ [weak self] in self?.finishRecord(nil) }
    }
    func t(_ zh:String,_ en:String)->String { english ? en : zh }
    func message(_ e:Error)->String {
        if let e=e as? DeckFault { return e.message(english) }
        if let e=e as? AIError { return LabText.modelError(e,language:english ? .en:.zh) }
        if e is CancellationError { return t("已取消。","Cancelled.") }
        return e.localizedDescription
    }
    func setAdded(_ flag:Bool) {
        guard flag != added || !flag && defaults.bool(forKey:"NuPhyLab.controlDeck.enabled") else { return }
        added=flag
        if flag {
            do {
                let loaded=try DeckStore(url:directory.appendingPathComponent("config.json"))
                _=try planner.inspect(loaded.file.config,in:loaded.file,source:"Load")
                store=loaded; loadError=nil
            }
            catch { store=nil; loadError=t("配置读取失败，原文件已保留。","Could not read your configuration. The original file is preserved.") }
        } else { defaults.set(false,forKey:"NuPhyLab.controlDeck.enabled"); defaults.removeObject(forKey:"NuPhyLab.controlDeck.pinnedOpen"); stop() }
        refresh()
    }
    func reloadRecoveredStore(_ url:URL) throws {
        let restored=try DeckStore(url:url)
        _=try planner.inspect(restored.file.config,in:restored.file,source:"Load")
        store=restored;loadError=nil;refresh()
    }
    func setSession(_ flag:Bool) {
        guard session != flag else { return }; session=flag
        if !flag { stop() }; refresh()
    }
    func stop() {
        keyLights.reset()
        overlay.hide(); cancelInteraction(); cancelRun(); input.interrupt(); input.setBindings([])
        mediaTask?.cancel(); mediaTask=nil; mediaState=nil; mediaGeneration=UUID(); coverID=""; coverData=nil; coverImage=nil
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer); self.observer=nil }
    }
    func cancelInteraction() {
        aiID=nil; aiTask?.cancel(); aiTask=nil; pending=nil; pendingModel=nil
        cancelVoice(); recorder.cancelRecording(); finishRecord(nil)
    }
    func finishRecord(_ value:DeckBinding?) {
        guard let reply=recordReply else { return }
        recordReply=nil; recorded=value; recorder.unregister(); activity()
        reply(["key":value.map { planner.binding($0) } ?? "", "cancelled":value==nil],nil)
    }
    func cancelRun() { runID=nil; runTask?.cancel(); runTask=nil }
    func refresh() {
        if active {
            let starting=observer==nil
            if observer==nil {
                let front=NSWorkspace.shared.frontmostApplication
                if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier { lastApp=front }
                observer=NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didActivateApplicationNotification,object:nil,queue:.main){ [weak self] note in
                    MainActor.assumeIsolated {
                        guard let self,let app=note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
                        self.lastApp=app; self.input.interrupt(); self.overlay.update()
                    }
                }
            }
            let keys=Set(config.cards.values.compactMap(\.binding))
            blockedKeys=Set(keys.filter { externalConflict($0) != nil || $0.systemReserved })
            input.setBindings(keys.subtracting(blockedKeys),systemEvents:systemInput)
            if starting && defaults.bool(forKey:"NuPhyLab.controlDeck.pinnedOpen") && config.scenes[activeScene]?.mode=="pinned" { overlay.display(notch:false) }
        } else { input.setBindings([]) }
        overlay.update()
    }
    private(set) var blockedKeys=Set<DeckBinding>()
    func refreshConflicts() {
        guard active else { return }
        let keys=Set(config.cards.values.compactMap(\.binding))
        let unavailable=Set(keys.filter { externalConflict($0) != nil || $0.systemReserved })
        if unavailable != blockedKeys || (systemInput && !keys.subtracting(unavailable).isEmpty && !input.ready && AXIsProcessTrusted()) { blockedKeys=unavailable; refresh() }
    }
    func reserved(_ value:VoiceShortcutValue)->String? {
        guard active,let c=config.cards.values.first(where: { $0.binding==DeckBinding(value) }) else { return nil }
        return t("控制台已使用此快捷键：","Control Deck uses this shortcut: ")+planner.title(c)
    }
    func route(_ key:DeckBinding)->String? {
        guard active,!blockedKeys.contains(key) else { return nil }
        // Panel editing and recording must never consume the editor's input.
        let front=NSWorkspace.shared.frontmostApplication
        let own=front?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        if own,NSApp.keyWindow?.firstResponder is NSTextView { return nil }
        let searching=overlay.searchFocused
        let app=own && !overlay.visible ? (front?.bundleIdentifier ?? "") : externalBundle
        let scene=config.active(app), copy=config
        return copy.cards.first { id,card in
            card.binding==key && (!searching || ["panel","notch"].contains(card.action) && !key.affectsTyping) && copy.matches(card,app:app,scene:scene,panel:overlay.visible)
                && targetAllowed(card.action) && issue(card.action,card.argument)==nil
        }?.key
    }
    func argumentIssue(_ action:String,_ arg:String)->String? {
        switch action {
        case "codex","app":
            let id=action=="codex" ? DeckSystem.codexID:arg
            return DeckCatalog.identifier(id) && system.installedURL(id) != nil ? nil:t("找不到所选应用：","App is not installed: ")+id
        case "appKey":
            let parts=arg.components(separatedBy:"|")
            guard parts.count==2, let key=DeckBinding.parse(parts[1]), key.mouse==nil,key.mods != 0 || VoiceHotkeyPolicy.functionCodes.contains(key.code),
                  !VoiceHotkeyPolicy.modifierCodes.contains(key.code) else { return t("请选择应用及有效的组合键。","Choose an app and a valid chord.") }
            return argumentIssue("app",parts[0])
        case "web": return DeckCatalog.validWeb(arg) ? nil:t("请输入完整的 HTTP 或 HTTPS 网址。","Enter a complete HTTP or HTTPS URL.")
        case "file": return DeckCatalog.validFile(arg) ? nil:t("请选择一个已有的文档或文件夹。","Choose an existing document or folder.")
        case "inputDevice","outputDevice":
            return DeckAudio.devices(action=="inputDevice").contains(where: { $0.uid==arg }) ? nil:t("音频设备目前不可用。","Audio device is unavailable.")
        case "labPage": return labFeatures().contains(arg) ? nil:t("请先在功能中心添加此功能。","Add this feature in Feature Center first.")
        case "customCommand": return commands().contains(where: { $0["id"]==arg }) ? nil:t("找不到此指令。","Saved command not found.")
        case "lighting": return lightingOptions().contains(where: { $0["id"]==arg }) ? nil:t("找不到这个灯光作品。","Lighting work not found.")
        case "shortcut","focus": return shortcutNames.contains(arg) ? nil:t("请先读取并选择已存在的 macOS 快捷指令。","Load and select an existing macOS Shortcut first.")
        default: return nil
        }
    }
    func issue(_ action:String,_ arg:String)->String? {
        if let v=labIssue(action,arg) { return v }
        if ["app","file","web","appKey","codex","shortcut","inputDevice","outputDevice","lighting","labPage","focus","customCommand"].contains(action),
           let invalid=argumentIssue(action,arg) { return invalid }
        return nil
    }
    func notify(_ text:String, failed:Bool=false) { notice=text; error=failed; overlay.update() }
    func mark(_ preview:DeckPreview, confirm:Bool, model:String?=nil) throws {
        if preview.config == config { pending=nil; pendingModel=nil; lastRows=[]; notify(t("当前配置已经相同。","Already configured.")); return }
        if confirm || !preview.warnings.isEmpty {
            pending=preview; pendingModel=model; lastRows=[]
            notify(t("请检查下面的更改。","Review the changes below.")); return
        }
        try commit(preview)
    }
    func commit(_ p:DeckPreview) throws {
        guard let store, store.file.revision==p.revision else { throw DeckFault.stale }
        if p.id==pending?.id,let pendingModel, pendingModel != modelIdentity { throw DeckFault.stale }
        // Permissions, device presence and other features' bindings may have changed during review.
        _=try planner.inspect(p.config,in:store.file,source:p.source)
        try store.commit(p)
        pending=nil; pendingModel=nil; lastRows=p.rows
        if p.source=="AI" { conversation.append("Applied: "+p.rows.prefix(12).map(redact).joined(separator:"; ")); conversation=Array(conversation.suffix(6)) }
        refreshConflicts(); refresh(); notify(t("已保存，并已重新读取绑定。","Saved and bindings refreshed."))
    }
    func redact(_ value:String)->String {
        value.replacingOccurrences(of:#"(?:https?://|/Users/|/Volumes/)\S+"#,with:"[local target]",options:.regularExpression)
    }
    private var lastMediaCheck=Date.distantPast
    func refreshMedia() {
        guard mediaTask==nil,Date().timeIntervalSince(lastMediaCheck)>3 else { return }
        lastMediaCheck=Date()
        let token=UUID();mediaGeneration=token
        mediaTask=Task { @MainActor in
            let track=try? await system.currentTrack(ask:false)
            guard !Task.isCancelled,mediaGeneration==token else { return }
            mediaState=track?.description
            let id=track?.coverID ?? ""
            if coverID != id {
                coverID=id;coverData=nil;coverImage=nil
                if let track {
                    let data=await system.cover(for:track)
                    guard !Task.isCancelled,mediaGeneration==token else { return }
                    coverData=data;coverImage=data.flatMap(NSImage.init(data:))
                }
            }
            mediaTask=nil;overlay.update()
        }
    }
    func liveStates()->[String:String] {
        var states=labStatus()
        if let (_,_,v)=DeckAudio.volume(false) { let n="\(Int((v*100).rounded()))%"; states["volumeUp"]=n; states["volumeDown"]=n }
        for (action,input) in [("mic",true),("outputMute",false)] {
            if let m=DeckAudio.isMuted(input) { states[action]=m ? t("已静音","Muted"):t("已开启","On") }
        }
        if let mediaState { states["musicInfo"]=mediaState; states["play"]=mediaState }
        return states
    }
    func snapshot()->[String:Any] {
        if active,config.cards.values.contains(where:{ ["musicInfo","play"].contains($0.action) }) { refreshMedia() }
        let p=planner
        let labels=config.cards.mapValues { p.binding($0.binding) }
        let states=liveStates()
        var o:[String:Any]=["needsRecovery":store==nil,"config":(try? DeckCodec.object(config)) ?? [:],"enabled":enabled,"revision":store?.file.revision ?? 0,
              "scene":activeScene,"states":states,"labels":labels,"permission":AXIsProcessTrusted(),"listening":input.ready,
              "model":configuration()?.model ?? "","error":error,"notice":loadError ?? notice,"rows":lastRows,
              "runLog":runLog,"running":runTask != nil,"working":aiTask != nil,"recording":recording,"transcript":transcript,
              "recent":recent,"commands":commands(),"features":labFeatures(),"works":lightingOptions(),"shortcuts":shortcutNames,
              "learned":learnedNames.mapValues { p.binding($0) }]
        o["history"] = store?.file.history.reversed().map { h -> [String:Any] in
            let changed=Set(h.before.cards.keys).union(h.after.cards.keys).sorted().filter { h.before.cards[$0] != h.after.cards[$0] }
            var rows=changed.compactMap { id -> String? in
                if let c=h.after.cards[id] { return p.summary(c) }
                return h.before.cards[id].map { t("移除","Remove")+" · "+p.summary($0) }
            }
            for id in Set(h.before.scenes.keys).union(h.after.scenes.keys).sorted() where h.before.scenes[id] != h.after.scenes[id] {
                rows.append(t("场景","Scene")+" · "+(h.after.scenes[id]?.name ?? h.before.scenes[id]?.name ?? id))
            }
            return ["id":h.id,"source":h.source,"time":ISO8601DateFormatter().string(from:h.date),"rows":rows]
        } ?? []

        if let coverData { o["artwork"]="data:image/jpeg;base64,"+coverData.base64EncodedString() }
        o["issues"]=config.cards.compactMapValues { c in
            if let k=c.binding, blockedKeys.contains(k) { return externalConflict(k) ?? t("系统保留快捷键。","Reserved by macOS.") }
            return issue(c.action,c.argument)
        }
        if let a=pending { o["pending"]=["id":a.id,"rows":a.rows,"warnings":a.warnings] }
        return o
    }
    func execute(_ id:String, onlyStep:Int?=nil) {
        guard active,!IsSecureEventInputEnabled(), let card=config.cards[id] else { return }
        if runTask != nil { notify(t("组合操作仍在运行，可以先取消。","An action is running. Cancel it to start another."),failed:true); return }
        let target=self.target
        guard targetAllowed(card.action) else { notify(t("请先结束当前输入或录制操作。","Finish the current interaction first."),failed:true); return }
        if let issue=issue(card.action,card.argument) { notify(issue,failed:true); return }
        if card.action=="group" { overlay.openGroup(id); return }
        let steps:[DeckStep]
        if let index=onlyStep {
            guard card.steps.indices.contains(index) else { return }; steps=[card.steps[index]]
        } else { steps=card.action=="sequence" ? card.steps:[DeckStep(action:card.action,argument:card.argument)] }
        let risky=steps.contains { step in
            if ["shortcut","focus","lock"].contains(step.action) { return true }
            guard step.action=="appKey", let chord=step.argument?.components(separatedBy:"|").last, let key=DeckBinding.parse(chord) else { return false }
            return [12,13,51,117].contains(key.code)
        }
        if risky && !confirmRun(card:card,steps:steps) { return }
        let token=UUID(); runID=token; runLog=[]
        if !["panel","notch","group"].contains(card.action) { overlay.beforeAction() }
        runTask=Task { @MainActor in
            var failed=false
            defer { if self.runID==token { self.runTask=nil; self.runID=nil; self.overlay.update() } }
            for (index,step) in steps.enumerated() {
                do {
                    if let wait=step.wait,wait>0 { try await Task.sleep(nanoseconds:UInt64(wait)*1_000_000) }
                    try Task.checkCancellation()
                    guard active,runID==token,!IsSecureEventInputEnabled(),targetAllowed(step.action) else { throw DeckFault.unavailable }
                    if let msg=issue(step.action,step.argument ?? "") { throw DeckFault(msg,msg) }
                    let effectiveTarget=index==0 ? target:self.target
                    let value=try await perform(step,target:effectiveTarget)
                    try Task.checkCancellation()
                    let item=DeckCatalog.byID[step.action]?.title(english) ?? step.action
                    runLog.append("\(index+1). \(item) · "+(value ?? t("已调用","Invoked")))
                } catch is CancellationError { return }
                  catch {
                    guard runID==token else { return }
                    failed=true; runLog.append("\(index+1). "+message(error))
                    if step.continueOnError != true { break }
                }
            }
            guard runID==token else { return }
            if !failed { recent=Array(([id]+recent.filter { $0 != id }).prefix(16)); defaults.set(recent,forKey:"NuPhyLab.controlDeck.recent") }
            if failed { notify(t("执行中出现错误，请查看逐步结果。","One or more steps failed. Review the action results."),failed:true) } else { notify(runLog.last ?? "") }
        }
    }
    private func confirmRun(card:DeckCard,steps:[DeckStep])->Bool {
        let alert=NSAlert(); alert.messageText=planner.title(card)
        alert.informativeText=steps.map { (DeckCatalog.byID[$0.action]?.title(english) ?? "")+" "+($0.argument ?? "") }.joined(separator:"\n")
        alert.addButton(withTitle:t("取消","Cancel")); alert.addButton(withTitle:t("执行","Run"))
        return alert.runModal() == .alertSecondButtonReturn
    }
    func perform(_ step:DeckStep,target:NSRunningApplication?) async throws -> String? {
        let a=step.action, arg=step.argument ?? ""
        switch a {
        case "panel","notch": overlay.toggle(notch:a=="notch")
        case "aiConfig": overlay.hide(); navigate("control-deck-ai")
        case "scene":
            guard let store else { throw DeckFault.unavailable }
            var c=config; guard c.scenes[arg] != nil else { throw DeckFault.invalid }; c.selected=arg; c.locked=true
            try commit(planner.inspect(c,in:store.file,source:"Panel"))
        case "musicInfo": let s=try await system.mediaInfo(ask:true); mediaState=s; return s
        default:
            if ["lab","device"].contains(DeckCatalog.byID[a]?.category ?? "") {
                guard let labRun else { throw DeckFault.unavailable }; return try await labRun(a,arg)
            }
            return try await system.run(a,arg,target:target)
        }
        return nil
    }
}
