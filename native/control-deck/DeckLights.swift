import Foundation

struct DeckLightSettings:Codable,Equatable {
    var enabled=false
    var mic="#DC321F",running="#598CFD",done="#32B780",scene="#F4C45A"
    var valid:Bool { [mic,running,done,scene].allSatisfy { $0.range(of:"^#[a-fA-F0-9]{6}$",options:.regularExpression) != nil } }
}

@MainActor final class DeckLightFeed {
    private var previous=Set<String>(), completedUntil=Date.distantPast
    private var last="",sentAt=TimeInterval(-100), serial=0
    var deliver:([String:Any])->Void={_ in}
    func reset() {
        previous=[];completedUntil = .distantPast
        guard !last.isEmpty else {return}
        publish([],device:[:],now:ProcessInfo.processInfo.systemUptime)
    }
    func sync(deck:ControlDeck,device:[String:Any],mode:String,tasks:[[String:Any]]?,now:Date=Date()) {
        guard deck.active,let settings=deck.config.lights,settings.enabled,device["connected"] as? Bool==true,device["armed"] as? Bool==true,
              device["readOnly"] as? Bool != true,(device["capabilities"] as? [String:Any])?["perKey"] as? Bool != false,
              device["connectionSessionId"] is String,device["modelId"] is String,["static","animation","paused"].contains(mode) else {reset();return}
        let active=Set((tasks ?? []).compactMap{$0["status"] as? String=="running" ? $0["id"] as? String:nil})
        if tasks==nil || !active.isEmpty {completedUntil = .distantPast}
        else if tasks?.contains(where:{($0["id"] as? String).map(previous.contains)==true && $0["status"] as? String=="completed"})==true {
            completedUntil=now.addingTimeInterval(6)
        }
        previous=active
        let cfg=deck.config,app=deck.externalBundle,scene=cfg.active(app)
        var entries=[UInt32:(priority:Int,color:String,pulse:Bool)]()
        let mic=DeckAudio.isMuted(true)
        for card in cfg.cards.values {
            guard let b=card.binding,b.mouse==nil,!deck.blockedKeys.contains(b),
                  cfg.matches(card,app:app,scene:scene,panel:deck.overlay.visible) else {continue}
            let value:(Int,String,Bool)
            if card.action=="mic",mic==true {value=(4,settings.mic,false)}
            else if card.action=="assistant",!active.isEmpty {value=(3,settings.running,true)}
            else if card.action=="assistant",tasks != nil,completedUntil>now {value=(2,settings.done,false)}
            else if card.scene==scene,scene != "default" {value=(1,settings.scene,false)}
            else {continue}
            if value.0 > (entries[b.code]?.priority ?? -1) {entries[b.code]=value}
        }
        let rows=entries.keys.sorted().compactMap { code ->[String:Any]? in
            guard let v=entries[code] else{return nil};return ["keyCode":Int(code),"color":v.color,"pulse":v.pulse]
        }
        publish(rows,device:device,now:ProcessInfo.processInfo.systemUptime)
    }
    private func publish(_ rows:[[String:Any]],device:[String:Any],now:TimeInterval) {
        let session=device["connectionSessionId"] as? String ?? "",model=device["modelId"] as? String ?? ""
        let signature=rows.isEmpty ? "" : session+model+String(decoding:(try? JSONSerialization.data(withJSONObject:rows,options:.sortedKeys)) ?? Data(),as:UTF8.self)
        guard signature != last || !signature.isEmpty && now-sentAt>=1.0 else{return}
        last=signature;sentAt=now;serial=max(serial+1,Int(now*1000000))
        deliver(["op":"controlDeckLights","rows":rows,"serial":serial,"connectionSessionId":session,"modelId":model])
    }
}
