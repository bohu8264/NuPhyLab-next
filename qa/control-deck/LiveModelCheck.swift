import Foundation
import Security
import LocalAuthentication

/// Opt-in live acceptance with synthetic deck data. Never writes to Lab's profile, queries other
/// accounts, prompts for Keychain access, or sends clipboard contents/window titles.
@MainActor enum LiveModelCheck {
    static func run(preferences:URL,output:URL,advanced:Bool=false) async throws {
        var rows=[[String:String]]()
        func write(_ status:String) throws {
            let report:[String:Any]=["status":status,"checks":rows]
            try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:output,options:.atomic)
        }
        let current=try JSONDecoder().decode(LabPreferences.self,from:Data(contentsOf:preferences)).configuration
        let account=try current.credentialAccount()
        var query=LabKeychain.query(account)
        let context=LAContext();context.interactionNotAllowed=true
        query[kSecUseAuthenticationContext as String]=context;query[kSecReturnData as String]=true
        var item:CFTypeRef?
        let status=SecItemCopyMatching(query as CFDictionary,&item)
        guard status==errSecSuccess,let raw=item as? Data,let credential=String(data:raw,encoding:.utf8),!credential.isEmpty else {
            try write("pending: the isolated test tool has no noninteractive access to the selected model credential");return
        }
        let suite="test.nuphylab.deck.live."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let deck=ControlDeck(directory:root,defaults:defaults,systemInput:false)
        defer {deck.setAdded(false);defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:root)}
        deck.english=false;deck.setAdded(true);deck.configuration={current}
        var lastProposal=""
        deck.request={config,prompt,images in
            let response=try await AIClient().send(configuration:config,prompt:prompt,images:images,apiKey:credential)
            if let obj=(try? JSONSerialization.jsonObject(with:Data(response.utf8))) as? [String:Any],let edits=obj["edits"] as? [[String:Any]] {
                let fields=edits.map { edit in edit.filter { ["kind","id","key","action","value","scene","scope"].contains($0.key) } }
                lastProposal=String(decoding:try JSONSerialization.data(withJSONObject:fields,options:.sortedKeys),as:UTF8.self)
            } else if let obj=(try? JSONSerialization.jsonObject(with:Data(response.utf8))) as? [String:Any] {
                lastProposal="envelope="+obj.keys.sorted().joined(separator:",")+" operation="+(obj["operation"] as? String ?? "")
            } else {lastProposal="No JSON envelope"}
            return response
        }
        _=try await ControlDeckChecks.rpc(deck,"enable",["value":true])
        if advanced {
            let requests=[
                "请创建名为“校对”的场景，里面放截图和系统设置两张卡片，都不要绑定按键。我要先看预览。",
                "创建一张叫“整理窗口”的组合卡片，第一步打开系统设置，第二步将窗口居中。只建卡，不执行。",
                "请推荐一个组合快捷键打开控制面板，先展示推荐方案。",
                "把 F16 绑定到截图，哦不对，最后要打开控制面板。"]
            for (index,text) in requests.enumerated() {
                let before=deck.config
                do {
                    _=try await ControlDeckChecks.rpc(deck,"ask",["prompt":text])
                    let preview=deck.pending
                    let config=preview?.config ?? deck.config
                    let cards=Array(config.cards.values)
                    let matches:Bool
                    switch index {
                    case 0:
                        let ids=Set(config.scenes.filter{$0.value.name=="校对"}.keys)
                        matches=ids.count==1 && Set(cards.filter{ids.contains($0.scene) && $0.binding==nil}.map(\.action)).isSuperset(of:["screenshot","settings"])
                    case 1: matches=cards.contains{$0.name=="整理窗口" && $0.action=="sequence" && $0.steps.map(\.action)==["settings","center"]}
                    case 2: matches=cards.contains{$0.action=="panel" && ($0.binding?.mods ?? 0) != 0}
                    default: matches=cards.contains{$0.action=="panel" && $0.binding==DeckBinding.parse("F16")}
                    }
                    let untouched=deck.config==before
                    let safe=matches && preview != nil && untouched
                    if let preview,safe {_=try await ControlDeckChecks.rpc(deck,"confirm",["id":preview.id])}
                    let saved=deck.config==config && (try? DeckStore(url:deck.store!.url).file.config)==config
                    let undoID=deck.store?.file.history.last?.id
                    if safe,saved,let undoID {
                        _=try await ControlDeckChecks.rpc(deck,"undo",["id":undoID])
                        if let undo=deck.pending {_=try await ControlDeckChecks.rpc(deck,"confirm",["id":undo.id])}
                    } else if preview != nil {_=try await ControlDeckChecks.rpc(deck,"discard")}
                    rows.append(["prompt":text,"provider":current.provider.rawValue,"model":current.model,"expectedMatch":String(matches),"previewBeforeWrite":String(untouched && preview != nil),"persisted":String(safe && saved),"originalRestored":String(deck.config==before),"proposedEdits":lastProposal])
                } catch {rows.append(["prompt":text,"outcome":deck.message(error),"originalRestored":String(deck.config==before),"proposedEdits":lastProposal])}
                try write("in progress")
            }
            try write(rows.allSatisfy{$0["persisted"]=="true" && $0["originalRestored"]=="true"} ? "passed":"review individual results");return
        }
        let cases:[(String,[(String,String)])]=[
            ("我想按 F17 的时候直接截图。",[("F17","screenshot")]),
            ("Make F18 toggle my system microphone, and F19 open System Settings.",[("F18","mic"),("F19","settings")]),
            ("把刚才的 F18 和 F19 互换一下。",[("F18","settings"),("F19","mic")])]
        for (text,expected) in cases {
            do {
                _=try await ControlDeckChecks.rpc(deck,"ask",["prompt":text])
                let requiredReview=deck.pending != nil
                if let preview=deck.pending {
                    guard expected.allSatisfy({ key,action in preview.config.cards.values.contains(where:{ $0.binding==DeckBinding.parse(key) && $0.action==action }) }) else { throw DeckFault.invalid }
                    _=try await ControlDeckChecks.rpc(deck,"confirm",["id":preview.id])
                }
                let correct=expected.allSatisfy{ key,action in
                    guard let b=DeckBinding.parse(key),let id=deck.route(b) else{return false}
                    return deck.config.cards[id]?.action==action
                }
                rows.append(["prompt":text,"provider":current.provider.rawValue,"model":current.model,"review":String(requiredReview),"persistedAndRouted":String(correct),"proposedEdits":lastProposal])
                guard correct else {try write("unexpected mapping");return}
            } catch {
                rows.append(["prompt":text,"outcome":deck.message(error).prefix(220).description,"proposedEdits":lastProposal])
                try write("live request did not complete acceptance");return
            }
        }
        try write("passed")
    }
}
