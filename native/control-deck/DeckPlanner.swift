import Foundation

@MainActor struct DeckPlanner {
    var english: Bool
    var conflict: (DeckBinding) -> String?
    var targetIssue: (String,String) -> String?
    var t: (String,String) -> String { { english ? $1 : $0 } }
    func title(_ card:DeckCard) -> String { card.name.isEmpty ? DeckCatalog.byID[card.action]?.title(english) ?? card.action : card.name }
    func binding(_ value:DeckBinding?) -> String { value.map { VoiceL10n.text($0.label,english:english) } ?? t("未绑定","Unbound") }
    func summary(_ card:DeckCard) -> String {
        let scope = ["global":t("全局","Global"),"app":card.application,"scene":card.scene,"panel":t("仅面板","Panel only")][card.scope] ?? ""
        let target = card.argument.isEmpty ? "" : " · " + card.argument
        let notch = card.notch == "none" ? "" : (card.notch == "fixed" ? t(" · 顶部固定"," · Notch pinned") : t(" · 场景顶部"," · Scene notch"))
        return "\(title(card))\(target) · \(binding(card.binding)) · \(scope)\(notch)"
    }
    func preview(_ edits:[DeckEdit], in file:DeckFile, source:String, recorded:DeckBinding? = nil) throws -> DeckPreview {
        guard (1...64).contains(edits.count) else { throw DeckFault.invalid }
        var config=file.config, touched=Set<String>(), warnings=[String]()
        for (index, edit) in edits.enumerated() {
            do {
                let id=edit.id ?? ""
                guard DeckCatalog.identifier(id) || edit.kind=="swap" && DeckCatalog.clean(id) else { throw DeckFault.invalid }
                switch edit.kind {
                case "card":
                    var c = config.cards[id] ?? DeckCard(action:edit.action ?? id)
                    if config.cards[id] == nil { c.order=(config.cards.values.map(\.order).max() ?? -1)+1 }
                    if let a=edit.action { c.action=a }
                    if let a=edit.argument { c.argument=a }
                    if let a=edit.name { c.name=a }
                    if let a=edit.icon { c.icon=a }
                    if let a=edit.color { c.color=a }
                    if let a=edit.group { c.group=a }
                    if let a=edit.scene { c.scene=a }
                    if let a=edit.scope { c.scope=a }
                    if let a=edit.application { c.application=a }
                    if let a=edit.notch { c.notch=a }
                    if let a=edit.size { c.size=a }
                    if let a=edit.order { c.order=a }
                    if let a=edit.favorite { c.favorite=a }
                    if let a=edit.steps { c.steps=a }
                    if let key=edit.key {
                        if key.isEmpty { c.binding=nil }
                        else if let recorded, key=="@recorded" || key==binding(recorded) { c.binding=recorded }
                        else if let value=config.inputs?[key] ?? DeckBinding.parse(key) { c.binding=value }
                        else { throw DeckFault("无法识别或独立监听「\(key)」，请在绑定时按下设备实际发送的键。","Cannot identify or observe “\(key)”. Record the key your device actually sends.") }
                    }
                    config.cards[id]=c; touched.insert(id)
                case "input":
                    guard ["knobLeft","knobRight","knobPress","aiKey"].contains(id) else { throw DeckFault.invalid }
                    var inputs=config.inputs ?? [:]
                    if edit.key=="" { inputs.removeValue(forKey:id) }
                    else if edit.key=="@recorded", let recorded {
                        guard !inputs.contains(where:{ $0.key != id && $0.value==recorded }) else { throw DeckFault("设备须为每个操作发出不同键位。","Each control must emit a distinct key.") }
                        inputs[id]=recorded
                    } else { throw DeckFault.invalid }
                    config.inputs=inputs
                case "removeCard":
                    guard config.cards.removeValue(forKey:id) != nil else { throw DeckFault.invalid }
                    for key in Array(config.cards.keys) where config.cards[key]?.group == id { config.cards[key]?.group="" }
                case "swap":
                    func owner(_ ref:String) throws ->String {
                        if config.cards[ref] != nil {return ref}
                        let matches=config.cards.filter { c in
                            if let key=DeckBinding.parse(ref) {return c.value.binding==key}
                            return title(c.value).caseInsensitiveCompare(ref) == .orderedSame
                        }
                        guard matches.count==1,let found=matches.first?.key else {
                            throw DeckFault("无法唯一确定要交换的两张卡片，请指定卡片或键位。","Specify two unambiguous cards or shortcuts to swap.")
                        }
                        return found
                    }
                    guard let value=edit.value else {throw DeckFault.invalid}
                    let a=try owner(id),b=try owner(value)
                    guard a != b,let first=config.cards[a],let second=config.cards[b] else {throw DeckFault.invalid}
                    config.cards[a]?.binding=second.binding;config.cards[b]?.binding=first.binding;touched.formUnion([a,b])
                case "scene":
                    var s=config.scenes[id] ?? DeckScene(name:edit.name ?? id)
                    if let name=edit.name { s.name=name }
                    if let apps=edit.apps { s.apps=apps }
                    if let mode=edit.mode { s.mode=mode }
                    if let columns=edit.columns { s.columns=columns }
                    if let fav=edit.favorite { s.favorite=fav }
                    config.scenes[id]=s
                case "removeScene":
                    guard id != "default", config.scenes.removeValue(forKey:id) != nil else { throw DeckFault.invalid }
                    let removed=Set(config.cards.keys.filter { config.cards[$0]?.scene == id })
                    config.cards=config.cards.filter { !removed.contains($0.key) }
                    for key in Array(config.cards.keys) where removed.contains(config.cards[key]?.group ?? "") { config.cards[key]?.group="" }
                    if config.defaultScene == id { config.defaultScene="default" }
                    if config.selected == id { config.selected=config.defaultScene }
                case "duplicateScene":
                    guard let original=edit.value, let s=config.scenes[original], config.scenes[id] == nil else { throw DeckFault.invalid }
                    var copy=s; copy.name=edit.name ?? s.name+" (2)"; copy.apps=[]; config.scenes[id]=copy
                    let cards=config.cards.filter { $0.value.scene == original }
                    let ids=Dictionary(uniqueKeysWithValues:cards.keys.map { ($0,UUID().uuidString) })
                    for (old,var c) in cards {
                        c.scene=id; c.group=ids[c.group] ?? c.group
                        if !["scene","panel"].contains(c.scope) { c.binding=nil }
                        config.cards[ids[old]!]=c
                    }
                case "setting":
                    switch id {
                    case "selected","default":
                        guard let scene=edit.value,config.scenes[scene] != nil else { throw DeckFault.invalid }
                        if id=="selected" { config.selected=scene } else { config.defaultScene=scene }
                    case "lightsEnabled","lightMic","lightRunning","lightDone","lightScene":
                        var lights=config.lights ?? DeckLightSettings()
                        guard let value=edit.value else {throw DeckFault.invalid}
                        switch id {
                        case "lightsEnabled":guard ["true","false"].contains(value) else{throw DeckFault.invalid};lights.enabled=value=="true"
                        case "lightMic":lights.mic=value
                        case "lightRunning":lights.running=value
                        case "lightDone":lights.done=value
                        default:lights.scene=value
                        }
                        guard lights.valid else {throw DeckFault.invalid};config.lights=lights
                    case "auto","locked","dynamicNotch":
                        guard let raw=edit.value, ["true","false"].contains(raw) else { throw DeckFault.invalid }
                        if id=="auto" { config.auto=raw=="true" }
                        if id=="locked" { config.locked=raw=="true" }
                        if id=="dynamicNotch" { config.dynamicNotch=raw=="true" }
                    default: throw DeckFault.invalid
                    }
                default: throw DeckFault.invalid
                }
            } catch {
                let issue=(error as? DeckFault)?.message(english) ?? error.localizedDescription
                let label=edit.key ?? edit.name ?? edit.id ?? "?"
                throw DeckFault("第 \(index+1) 项（\(label)）未应用，整批已保留原设置。\(issue)",
                                "Item \(index+1) (\(label)) failed. No items were applied. \(issue)")
            }
        }
        // Resolve only old, untouched bindings. Two competing requests in the
        // same transaction must be corrected by the user, in either order.
        for id in touched.sorted() {
            guard let card=config.cards[id], let key=card.binding else { continue }
            for other in Array(config.cards.keys).sorted() where other != id {
                guard let old=config.cards[other], config.collision(card,old) else { continue }
                guard !touched.contains(other) else { throw DeckFault("同批键位重复：\(binding(key)) · \(title(card)) / \(title(old))。整批未应用。","Duplicate binding in this batch: \(binding(key)) · \(title(card)) / \(title(old)). Nothing applied.") }
                warnings.append("\(binding(key)) · \(title(old)) → \(title(card))")
                config.cards[other]?.binding=nil
            }
        }
        return try inspect(config, in:file, source:source, warnings:warnings)
    }
    func inspect(_ c:DeckConfig, in file:DeckFile, source:String, warnings initial:[String]=[]) throws -> DeckPreview {
        guard c.cards.count<=160, (1...32).contains(c.scenes.count), c.scenes["default"] != nil,
              c.scenes[c.selected] != nil, c.scenes[c.defaultScene] != nil else { throw DeckFault.invalid }
        var apps=Set<String>(), warnings=initial, rows=[String]()
        guard c.lights?.valid != false else {throw DeckFault.invalid}
        if c.lights != file.config.lights {rows.append(t("更新按键状态灯","Update key status lights"))}
        let transferring=["Import","Backup","Undo"].contains(source)
        func availability(_ problem:String?,_ label:String) throws {
            guard let problem else { return }
            guard transferring else { throw DeckFault(label+"："+problem+"。整批未应用。",label+": "+problem+" No items applied.") }
            warnings.append(label+" · "+problem)
        }
        if let inputs=c.inputs {
            let names=Set(["knobLeft","knobRight","knobPress","aiKey"])
            guard Set(inputs.keys).isSubset(of:names), Set(inputs.values).count==inputs.count, inputs.values.allSatisfy({$0.valid}) else { throw DeckFault.invalid }
        }
        if source=="Import",c.inputs?.isEmpty==false {warnings.append(t("请核对新设备实际发送的旋钮和 AI 键。","Verify the knob and AI key events on this device."))}
        if c.inputs != file.config.inputs { rows.append(t("更新设备触发键","Update learned device controls")) }
        for (id,s) in c.scenes.sorted(by: { $0.key < $1.key }) {
            guard DeckCatalog.identifier(id), id != "all", DeckCatalog.clean(s.name), (id=="default" || !s.name.isEmpty),
                  s.apps.count<=32, (2...6).contains(s.columns), ["temporary","continuous","pinned"].contains(s.mode) else { throw DeckFault.invalid }
            for app in s.apps {
                guard DeckCatalog.identifier(app), apps.insert(app).inserted else { throw DeckFault("一个应用只能自动切换到一个场景。","An app can activate only one scene.") }
                if file.config.scenes[id]?.apps.contains(app) != true { try availability(targetIssue("app",app),s.name) }
            }
            if s != file.config.scenes[id] { rows.append(t("场景","Scene")+" · "+(s.name.isEmpty ? id : s.name)+" · "+s.apps.joined(separator:", ")+" · \(s.columns) × · "+s.mode) }
        }
        for (id,card) in c.cards.sorted(by: { $0.key < $1.key }) {
            guard DeckCatalog.identifier(id), DeckCatalog.byID[card.action] != nil,
                  DeckCatalog.clean(card.name), DeckCatalog.clean(card.argument,limit:2048),
                  DeckCatalog.clean(card.icon,limit:64), card.color.isEmpty || card.color.range(of:"^#[0-9a-fA-F]{6}$",options:.regularExpression) != nil,
                  ["all"].contains(card.scene) || c.scenes[card.scene] != nil, ["global","app","scene","panel"].contains(card.scope),
                  ["none","fixed","scene"].contains(card.notch), (1...2).contains(card.size), (0...1000000).contains(card.order),
                  card.scope != "scene" || card.scene != "all", card.scope != "app" || DeckCatalog.identifier(card.application),
                  card.binding?.valid != false, card.steps.count<=24 else { throw DeckFault.invalid }
            var group=card.group, path=Set([id])
            while !group.isEmpty {
                guard let parent=c.cards[group], parent.action=="group", path.insert(group).inserted,
                      parent.scene=="all" || parent.scene==card.scene else { throw DeckFault.invalid }
                group=parent.group
            }
            let old=file.config.cards[id]
            func actionCheck(_ action:String,_ arg:String,changed:Bool) throws {
                guard DeckCatalog.byID[action] != nil, DeckCatalog.clean(arg,limit:2048),
                      !DeckCatalog.argumentActions.contains(action) || !arg.isEmpty else { throw DeckFault.invalid }
                if action=="scene", c.scenes[arg]==nil { throw DeckFault.invalid }
                if action=="web",!DeckCatalog.validWeb(arg) {throw DeckFault.invalid}
                if action=="file",!arg.hasPrefix("/") {throw DeckFault.invalid}
                if action=="app",!DeckCatalog.identifier(arg) {throw DeckFault.invalid}
                if changed {try availability(targetIssue(action,arg),title(card)+" · "+binding(card.binding))}

            }
            try actionCheck(card.action,card.argument,changed:card.action != old?.action || card.argument != old?.argument || card.binding != nil && card.binding != old?.binding)
            if card.scope=="app",card.application != old?.application || old?.scope != "app" { try availability(targetIssue("app",card.application),title(card)) }
            guard (card.action=="sequence") == !card.steps.isEmpty else { throw DeckFault.invalid }
            for step in card.steps {
                guard !["sequence","group","aiConfig","panel","notch"].contains(step.action), (0...30000).contains(step.wait ?? 0) else { throw DeckFault.invalid }
                try actionCheck(step.action,step.argument ?? "",changed:card.steps != old?.steps)
            }
            if let key=card.binding {
                if let other=c.cards.first(where: { $0.key != id && c.collision(card,$0.value) }) {
                    throw DeckFault("重复键位：\(title(card)) / \(title(other.value))。","Conflicting bindings: \(title(card)) / \(title(other.value)).")
                }
                if key != old?.binding || card.scope != old?.scope || card.application != old?.application || card.scene != old?.scene || old?.action != card.action {
                    if key.systemReserved { throw DeckFault("系统保留了 \(binding(key))。","macOS reserves \(binding(key)).") }
                    if let issue=conflict(key) { throw DeckFault(issue,issue) }
                    if key.affectsTyping && card.scope != "panel" {
                        warnings.append(t("这个绑定会占用正常输入：","This intercepts normal typing: ")+binding(key))
                    }
                }
            }
            if card != old {
                if let old, old.binding != nil && (old.binding != card.binding || old.action != card.action || old.argument != card.argument || old.steps != card.steps) {
                    warnings.append(summary(old)+" → "+summary(card))
                }
                rows.append(summary(card))
                for (i,step) in card.steps.enumerated() {
                    rows.append("  \(i+1). "+(DeckCatalog.byID[step.action]?.title(english) ?? step.action)+" "+(step.argument ?? ""))
                }
            }
        }
        for id in Set(file.config.cards.keys).subtracting(c.cards.keys).sorted() {
            let text=t("移除","Remove")+" · "+summary(file.config.cards[id]!)
            rows.append(text); warnings.append(text)
        }
        for id in Set(file.config.scenes.keys).subtracting(c.scenes.keys).sorted() {
            let text=t("移除场景","Remove scene")+" · "+(file.config.scenes[id]?.name ?? id)
            rows.append(text); warnings.append(text)
        }
        if c.selected != file.config.selected || c.defaultScene != file.config.defaultScene || c.auto != file.config.auto || c.locked != file.config.locked || c.dynamicNotch != file.config.dynamicNotch {
            rows.append(t("场景切换和顶部显示","Scene switching and notch display")+" · \(c.selected) / \(c.defaultScene)")
        }
        return DeckPreview(revision:file.revision,config:c,rows:rows,warnings:warnings,source:source)
    }
}
