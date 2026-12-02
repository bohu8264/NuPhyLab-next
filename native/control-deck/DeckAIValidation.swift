import Foundation
import CryptoKit

/// A model proposes edits. Only the local, versioned plan can change a binding.
@MainActor enum DeckAIValidation {
    static let editKeys: Set<String> = ["kind","id","name","action","argument","key","scope","scene","application","group","notch","icon","color","size","order","favorite","steps","apps","columns","mode","value"]
    static func responseObject(_ response:String) throws ->[String:Any] {
        guard response.utf8.count<=32768 else {throw AIError.invalidResponse}
        let clean=response.trimmingCharacters(in:.whitespacesAndNewlines)
        var lines=clean.components(separatedBy:.newlines)
        if let first=lines.first,["\u{60}\u{60}\u{60}json","\u{60}\u{60}\u{60}"].contains(first.lowercased()),lines.last=="\u{60}\u{60}\u{60}" {
            lines.removeFirst();lines.removeLast()
        }
        let raw=try JSONSerialization.jsonObject(with:Data(lines.joined(separator:"\n").utf8))
        var object:[String:Any]
        if let json=raw as? [String:Any] {
            if json["kind"] is String {object=["edits":[json]]}
            else if json["operation"] as? String=="swap",Set(json.keys).isSubset(of:["operation","id","value"]),let a=json["id"] as? String,let b=json["value"] as? String {
                object=["edits":[["kind":"swap","id":a,"value":b]]]
            } else {object=json}
        } else if let edits=raw as? [[String:Any]] {object=["edits":edits]} else {throw AIError.invalidResponse}
        try validateShape(object)
        if let op=object["operation"] as? String,!["audit","undo"].contains(op) {throw AIError.invalidResponse}
        return object
    }
    static func validateShape(_ object: [String:Any]) throws {
        if object["question"] != nil {
            guard Set(object.keys).isSubset(of:["question","edits"]), let q=object["question"] as? String, !q.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { throw AIError.invalidResponse }
            return
        }
        if object["operation"] != nil {
            guard Set(object.keys).isSubset(of:["operation","history","edits"]) else { throw AIError.invalidResponse }
            return
        }
        guard Set(object.keys).isSubset(of:["edits","recommended"]),let edits=object["edits"] as? [[String:Any]],(1...64).contains(edits.count) else { throw AIError.invalidResponse }
        var ids=Set<String>()
        for edit in edits {
            guard let kind=edit["kind"] as? String,let id=edit["id"] as? String,ids.insert(kind+"/"+id).inserted else { throw AIError.invalidResponse }
            let allowed:Set<String>
            switch kind {
            case "card": allowed=editKeys.subtracting(["apps","columns","mode","value"])
            case "scene": allowed=["kind","id","name","apps","columns","mode","favorite"]
            case "removeCard","removeScene": allowed=["kind","id"]
            case "swap","setting": allowed=["kind","id","value"]
            case "duplicateScene": allowed=["kind","id","value","name"]
            default: throw AIError.invalidResponse
            }
            guard Set(edit.keys).isSubset(of:allowed) else { throw AIError.invalidResponse }
            if let steps=edit["steps"] {
                guard let steps=steps as? [[String:Any]],steps.allSatisfy({ Set($0.keys).isSubset(of:["action","argument","wait","continueOnError"]) && $0["action"] is String }) else { throw AIError.invalidResponse }
            }
        }
    }
    static func fingerprint(_ text:String,model:String)->String {
        SHA256.hash(data:Data((model+"\n"+text.trimmingCharacters(in:.whitespacesAndNewlines)).utf8)).map { String(format:"%02x",$0) }.joined()
    }
    /// An unknown phrasing still reaches the model and the review UI. Only an
    /// independently recognizable, literal mapping qualifies for automatic apply.
    static let actionWords:[String:[String]]=[
        "screenshot":["截图","截屏","screenshot","screen capture"],"codex":["codex"],
        "voice":["语音输入","听写","dictation","voice input"],"clipboard":["剪贴板","剪切板","clipboard"],
        "screen":["屏幕感知","screen awareness"],"assistant":["任务","task","ai 助手","ai assistant"],
        "mic":["麦克风","microphone","mic mute"],"previous":["上一首","previous"],"next":["下一首","next track"],
        "play":["播放","暂停","pause","play"],"panel":["控制面板","control panel"],"notch":["顶部控制台","notch controls"],
        "volumeUp":["增加音量","提高音量","volume up"],"volumeDown":["降低音量","volume down"],
        "settings":["系统设置","system settings"],"pick":["取色","color picker"]
    ]
    static func literalAction(_ action:String,in clause:String)->Bool {
        let matches=actionWords.filter { _,words in words.contains { clause.localizedCaseInsensitiveContains($0) } }.map(\.key)
        if action=="assistant" && matches.contains("assistant") && matches.contains("codex") { return true }
        return matches==[action]
    }
    private static let literalKeyPattern=try! NSRegularExpression(pattern:
        #"(?i)(?<![A-Za-z0-9])(?:(?:(?:command|cmd|ctrl|control|shift|alt|option)\s*\+\s*)+(?:F(?:1[0-9]|20|[1-9])|[A-Z0-9]|space|return|enter)|[⌘⇧⌃⌥]+[A-Za-z0-9]|F(?:1[0-9]|20|[1-9])|mouse\s*[4-9]|(?:mouse\s+side(?:\s+button)?|side\s+button|鼠标侧键)\s*[1-9])(?![A-Za-z0-9])"#)
    static func literalKeys(in clause:String)->Set<DeckBinding> {
        let ns=clause as NSString
        return Set(literalKeyPattern.matches(in:clause,range:NSRange(location:0,length:ns.length)).compactMap {
            let token=ns.substring(with:$0.range).replacingOccurrences(of:#"(?i)\bmouse\s+(?=[0-9])"#,with:"Mouse",options:.regularExpression)
            return DeckBinding.parse(token)
        })
    }
    /// A fully specified exchange has only one valid outcome. Resolve the two
    /// existing owners locally, even if a model confuses recent edits with undo.
    static func explicitExchange(_ text:String, file:DeckFile)->[String:Any]? {
        guard text.count<=120 else {return nil}
        let ns=text as NSString
        let masked=literalKeyPattern.stringByReplacingMatches(in:text,range:NSRange(location:0,length:ns.length),withTemplate:"@")
            .lowercased().trimmingCharacters(in:CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:"。.!！")))
        let names:[String]
        let pairPattern = #"^(?:(?:请|麻烦|帮我|please\s+)*(?:(?:把|将)?(?:刚才(?:设置)?的)?\s*@\s*(?:和|与|跟|、)\s*@\s*(?:的)?(?:快捷键|键位|功能|绑定)?\s*(?:对调|互换|交换)(?:一下)?|(?:交换|互换|对调)\s*@\s*(?:和|与|跟|、)\s*@\s*(?:的)?(?:快捷键|键位|功能|绑定)?|(?:swap|switch|exchange)\s+(?:the\s+(?:bindings|actions)\s+(?:of|on|for)\s+)?@\s+(?:and|with)\s+@))$"#
        if masked.range(of:pairPattern,options:.regularExpression) != nil {
            let keys=literalKeys(in:text)
            guard keys.count==2 else {return nil}
            let owners=keys.map {key in file.config.cards.filter {$0.value.binding==key}.map(\.key)}
            guard owners.allSatisfy({$0.count==1}) else {return nil}
            names=owners.flatMap{$0}.sorted()
        } else if masked.range(of:#"^(?:请|帮我)?(?:把|将)?(?:刚才|上次|之前)(?:设置)?的?(?:这|那)?两个(?:功能|键位|快捷键|绑定)(?:交换|互换|对调)(?:一下)?$|^(?:please )?swap (?:the |my )?(?:last|previous) two (?:bindings|shortcuts)$"#,options:.regularExpression) != nil,let last=file.history.last {
            names=Set(last.before.cards.keys).union(last.after.cards.keys).filter {
                last.before.cards[$0] != last.after.cards[$0] && file.config.cards[$0]?.binding != nil
            }.sorted()
        } else {return nil}
        guard names.count==2 else {return nil}
        return ["edits":[["kind":"swap","id":names[0],"value":names[1]]]]
    }
    /// An explicit spoken self-correction can replace the action on one key.
    /// Reconcile only an exact action name after the correction marker. Scopes,
    /// sequences and other free-form instructions stay in the normal review flow.
    static func reconcileCorrection(_ text:String, proposal:[String:Any], config:DeckConfig)->[String:Any]? {
        guard text.count<130,let marker=text.range(of:#"(?i)哦?不对|说错了|scratch that|actually"#,options:[.regularExpression,.backwards]),
              text.range(of:#"(?i)场景|仅在|在.*中|分组|然后|步骤|只在|\bin\b|\bthen\b|\bscene\b"#,options:.regularExpression)==nil else {return nil}
        let before=String(text[..<marker.lowerBound]),keys=literalKeys(in:before)
        guard keys.count==1,literalKeys(in:text)==keys,let key=keys.first else {return nil}
        let raw=String(text[marker.upperBound...]).lowercased()
        let residual=raw.replacingOccurrences(of:#"^(?:[\s，,、]+|最后|我想|我要|改成|改为|换成|要|请|打开|use |open |make it |the )+"#,with:"",options:.regularExpression)
            .trimmingCharacters(in:CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:"。.!！")))
        let matches=actionWords.filter { !DeckCatalog.argumentActions.contains($0.key) && $0.value.contains(residual) }
        guard matches.count==1,let action=matches.first?.key else {return nil}
        if let edits=proposal["edits"] as? [[String:Any]],edits.count==1,let edit=edits.first,edit["kind"] as? String=="card",
           edit["action"] as? String==action,let rawKey=edit["key"] as? String,DeckBinding.parse(rawKey)==key {return nil}
        let ns=before as NSString
        guard let occurrence=literalKeyPattern.firstMatch(in:before,range:NSRange(location:0,length:ns.length)) else {return nil}
        let rawKey=ns.substring(with:occurrence.range)
        guard DeckBinding.parse(rawKey)==key else {return nil}
        let candidates=config.cards.filter {$0.value.action==action && $0.value.binding==nil && $0.value.scene=="all" && $0.value.scope=="global" && $0.value.group.isEmpty}
        let id=candidates.count==1 ? candidates.first!.key : "card-"+UUID().uuidString.lowercased()
        return ["edits":[["kind":"card","id":id,"action":action,"key":rawKey]],"recommended":true]
    }
    static func canApplyDirectly(_ edits:[DeckEdit], preview:DeckPreview, before:DeckConfig, text:String) throws -> Bool {
        let bindings=edits.filter { $0.kind=="card" && !($0.key ?? "").isEmpty }
        guard !bindings.isEmpty,bindings.count==edits.count else { return false }
        let clauses=text.components(separatedBy:CharacterSet(charactersIn:"，,；;。").union(.newlines))
        let correction=text.range(of:#"(?i)不对|别用|改口|其实|不要|先别|actually|instead|rather|scratch that|\bdon.t\b|\bnot\b"#,options:.regularExpression) != nil
        let distinct=Set(clauses.flatMap { literalKeys(in:$0) })
        let used=Set(bindings.compactMap { edit in edit.id.flatMap { preview.config.cards[$0]?.binding } })
        if !correction,!distinct.isEmpty,distinct != used {
            throw DeckFault("模型返回的键位与原话不一致，整批未应用。请核对后重试。","The proposed keys do not match your request. No changes were applied.")
        }
        if correction || text.range(of:#"(?i)推荐|建议|预览|先看看|方案|能不能|是否|不确定|[?？]|\b(?:recommend|suggest|preview|maybe|should|could|might)\b"#,options:.regularExpression) != nil { return false }
        return bindings.allSatisfy { edit in
            guard let id=edit.id,let key=edit.key,let card=preview.config.cards[id],card.scope=="global",card.scene=="all",card.steps.isEmpty,
                  before.cards[id].map({ $0.action==card.action }) ?? true,
                  card.group.isEmpty,card.notch=="none",edit.size==nil,edit.application==nil,edit.icon==nil,edit.color==nil,edit.order==nil,edit.favorite==nil,
                  let clause=clauses.first(where:{ControlDeck.mentions(key,in:$0)}),literalAction(card.action,in:clause) else { return false }
            return clauses.filter { ControlDeck.mentions(key,in:$0) }.count==1 && !DeckCatalog.argumentActions.contains(card.action)
        }
    }
}
