import AppKit
import CoreImage
import Network
import Carbon

// All changes, including socket callbacks and mouse-up cleanup, run on the main queue.
final class PhoneTrackpad {
    private final class Peer {
        let socket: NWConnection
        let ip: String
        let wire: PadWire
        var seen: Double
        var base: Double?
        var lastStamp = -1.0
        var allowance = 300
        var rateStart: Double
        init(_ c:NWConnection,_ ip:String,_ key:Data,_ now:Double) {
            socket=c; self.ip=ip; wire=PadWire(key); seen=now; rateStart=now
        }
    }
    // Pairing uses an ephemeral HTTP port. Keep only the wheel preference on
    // this Mac, independent of the phone browser's origin and pairing secrets.
    private static let wheelKey = "phoneTrackpadWheelSpeed"
    static func validSpeed(_ x: Double) -> Bool {
        (0.5...8).contains(x) && (x*2).rounded() == x*2
    }
    private let preferences: UserDefaults?
    private var wheelSpeed: Double
    private let output: PadOutput
    private let page: () -> Data?
    private let networks: () -> [PadAddress]
    private let clock: () -> TimeInterval
    private var transport: PadTransport?
    private var address: PadAddress?
    private var timer: DispatchSourceTimer?
    private var secret = Data()
    private var peers = [ObjectIdentifier:Peer]()
    private var selected: Peer?
    private var phase = "off"
    private var message = ""
    private var qr = ""
    private var match = ""
    private var phone = ""
    private var deadline = 0.0
    private var lastInput = 0.0
    private var nextRefresh = 0.0
    private var requestID = ""
    var sessionAvailable: () -> Bool = { !IsSecureEventInputEnabled() }
    var changed: (() -> Void)?
    var certificates: PadCertificates?
    var voiceUsesAPI: () -> Bool = { false }
    var beginVoice: ((Bool, @escaping (String) -> Void) -> Void)?
    var finishVoice: ((Data) -> Void)?
    var cancelVoice: (() -> Void)?
    private var secure = false
    private var voiceRequested = false
    private var approvedAPI = false
    private var voiceID: UUID?
    private var voiceStart = 0.0
    private var voiceLast = 0.0
    private var processing = false
    private var awaitingRelease = false
    private var audio = Data()
    private var peak = 0
    private var provisioning: UUID?
    var running: Bool { transport != nil || provisioning != nil }
    private let endpointOverride: ((String) -> PadTLS?)?
    private func endpoint(_ ip: String) -> PadTLS? {
        endpointOverride?(ip) ?? certificates?.endpoint(ip)
    }
    init(output:PadOutput = PointerOutput(),
         page:@escaping ()->Data? = {
             guard let root = Bundle.main.resourceURL else { return nil }
             return try? Data(contentsOf:root.appendingPathComponent("ui/dist/phone-trackpad.html"))
         }, networks:@escaping ()->[PadAddress] = PadAddress.available,
         clock:@escaping ()->Double = { ProcessInfo.processInfo.systemUptime },
         preferences:UserDefaults? = .standard,
         endpoint: ((String) -> PadTLS?)? = nil) {
        self.endpointOverride = endpoint
        self.preferences=preferences
        let saved = preferences?.double(forKey:Self.wheelKey) ?? 0
        wheelSpeed = Self.validSpeed(saved) ? saved : 3
        self.output=output;self.page=page;self.networks=networks;self.clock=clock
    }
    private func image(_ text:String) -> String? {
        guard let filter = CIFilter(name:"CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8),forKey:"inputMessage")
        filter.setValue("M",forKey:"inputCorrectionLevel")
        guard let code = filter.outputImage?.transformed(by:.init(scaleX:8,y:8)),
              let png = CIContext(options:[.useSoftwareRenderer:true]).pngRepresentation(of:code,format:.RGBA8,
                colorSpace:CGColorSpaceCreateDeviceRGB()) else { return nil }
        return "data:image/png;base64,"+png.base64EncodedString()
    }
    func status() -> [String:Any] {
        let available = networks()
        let ready = available.map(\.ip).filter { endpoint($0) != nil }
        return ["phase":phase,"reason":message,"permission":output.permitted,
                "preparing":provisioning != nil,
                "secure":secure,"voiceReady":ready,"voiceRequested":voiceRequested,
                "voiceAPI":phase == "connected" && secure ? approvedAPI : voiceUsesAPI(),
                "dictating":voiceID != nil && !processing && !awaitingRelease,
                "networks":available.map(\.ip),"address":address?.ip ?? "","peer":selected?.ip ?? "",
                "device":phone,"qr":phase=="scan" ? qr : "","code":match,"requestID":requestID,
                "seconds":max(0,Int(ceil(deadline-clock())))]
    }
    func command(_ body:[String:Any]) -> [String:Any] {
        switch body["op"] as? String {
        case "start" where !running: start(body["address"] as? String, pointerOnly:body["pointerOnly"] as? String == "true")
        case "usePointer":
            guard let ip = address?.ip, ip == body["address"] as? String else { break }
            if phase == "scan" && secure { stop() }
            else if phase != "securing" { break }
            start(ip, pointerOnly:true)
        case "connectVoice":
            guard provisioning == nil else { break }
            guard output.permitted else { message = "permission"; break }
            guard sessionAvailable() else { message = "locked"; break }
            guard let ip = body["address"] as? String,
                  networks().contains(where: { $0.ip == ip }) else { message = "network"; break }
            guard !running || (!secure && address?.ip == ip && (phase == "scan" || phase == "connected")) else { break }
            if endpoint(ip) == nil {
                message = ""
                var response = status()
                response["reviewVoice"] = ip
                return response
            }
            // Only replace the pointer session on explicit Mac action, once
            // the identity is ready. Never hand an HTTP tab the HTTPS secret.
            if running { stop(forVoice:true) }
            start(ip, requireVoice:true)
        case "prepareVoice" where provisioning == nil:
            guard let certificates, output.permitted, sessionAvailable(),
                  body["consent"] as? String == "lancert-le-v1.8",
                  let ip = networks().first(where:{ $0.ip == body["address"] as? String }),
                  !running || (!secure && address == ip && (phase == "scan" || phase == "connected")) else { break }
            guard endpoint(ip.ip) == nil else { break }
            let request = UUID()
            if !running { phase = "securing"; address = ip }
            provisioning = request; message = ""
            changed?()
            certificates.prepare(ip.ip) { [weak self] error in
                guard let self, self.provisioning == request else { return }
                self.provisioning = nil
                if self.transport == nil {
                    self.phase = "off"; self.address = nil
                    if self.networks().contains(ip) {
                        self.start(ip.ip, pointerOnly:!error.isEmpty, requireVoice:error.isEmpty)
                    } else { self.message = "network" }
                }
                // Never interrupt a scan, approval or drag for a certificate.
                if self.transport != nil { self.message = error }
                self.changed?()
            }
        case "stop":stop()
        case "accept","deny":
            guard phase=="confirm", let peer=selected, body["requestID"] as? String == requestID else { break }
            guard body["op"] as? String == "accept", clock()<deadline, sessionAvailable(),output.permitted else {
                stop("denied");break
            }
            // Retire the QR and static page. Only this tab receives the new reconnect key.
            approvedAPI = secure && voiceUsesAPI()
            secret=PadWire.secret()
            transport?.closePage()
            for other in Array(peers.values) where other !== peer { transport?.drop(other.socket) }
            activate(peer)
        default:break
        }
        return status()
    }
    private func start(_ requested:String?, pointerOnly:Bool = false, requireVoice:Bool = false) {
        func failed(_ reason:String) {
            if running { stop(reason) } else { message = reason }
        }
        guard output.permitted else { failed("permission");return }
        guard sessionAvailable() else { failed("locked");return }
        guard let ip=networks().first(where:{requested == nil || $0.ip == requested}) else {failed("network");return}
        guard let data=page(),!data.isEmpty else { failed("page");return }
        let tls = pointerOnly ? nil : endpoint(ip.ip)
        guard !requireVoice || tls != nil else { message="certificate"; return }
        secure = tls != nil
        let link=PadTransport(address:ip,page:data,secure:tls)
        transport=link;address=ip;phase="starting";message="";deadline=clock()+10
        secret=PadWire.secret()
        link.onReady={ [weak self, weak link] origin,port in
            guard let self,let link,self.transport === link,self.phase=="starting" else {return}
            let url="\(origin)/#\(port).\(PadWire.hex(self.secret))"
            guard let png=self.image(url) else {self.stop("page");return}
            self.qr=png;self.phase="scan";self.deadline=self.clock()+120
        }
        link.onFailure={ [weak self, weak link] in
            guard let self, let link, self.transport === link else { return }
            self.stop("network")
        }
        link.onOpen={ [weak self] c,ip in self?.open(c,ip) }
        link.onData={ [weak self] c,data in self?.receive(c,data) }
        link.onClose={ [weak self] c in self?.closed(c) }
        do {try link.start()} catch { stop("network"); return }
        let timer=DispatchSource.makeTimerSource(queue:.main)
        self.timer=timer
        timer.schedule(deadline:.now()+0.2,repeating:.milliseconds(200),leeway:.milliseconds(30))
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        changed?()
    }
    func stop(_ reason:String = "", forVoice:Bool = false) {
        guard running || reason.isEmpty else { return }
        if provisioning != nil { provisioning = nil; certificates?.cancel() }
        abortVoice()
        secure = false; approvedAPI = false; voiceRequested = false
        output.release()
        timer?.cancel();timer=nil
        if let selected, let final = try? selected.wire.seal(forVoice ? ["stop","voiceSetup"] : ["stop"]) {
            transport?.finish(selected.socket,final)
        }
        transport?.stop();transport=nil
        peers.removeAll();selected=nil;address=nil
        secret=Data();match="";phone="";qr="";requestID="";phase="off";message=reason
        deadline=0;nextRefresh=0
        changed?()
    }
    private func open(_ c:NWConnection,_ ip:String) {
        guard phase=="scan" || phase=="reconnect",clock()<deadline else {transport?.drop(c);return}
        let peer=Peer(c,ip,secret,clock())
        peers[ObjectIdentifier(c)]=peer
        transport?.send(c,peer.wire.challenge)
    }
    private func send(_ peer:Peer,_ parts:[String]) {
        guard let bytes=try? peer.wire.seal(parts) else {transport?.drop(peer.socket);return}
        transport?.send(peer.socket,bytes)
    }
    private func activate(_ peer:Peer) {
        selected=peer;phase="connected";match="";qr="";requestID="";deadline=0
        lastInput=clock();peer.seen=lastInput
        let route = secure && beginVoice != nil ? (approvedAPI ? "api" : "local") : "off"
        send(peer,["ready",PadWire.hex(secret),String(wheelSpeed),route])
    }
    private func closed(_ c:NWConnection) {
        guard let peer=peers.removeValue(forKey:ObjectIdentifier(c)), selected === peer else { return }
        abortVoice()
        output.release()
        selected=nil
        if phase=="connected" {phase="reconnect";deadline=clock()+25}
        else {stop("ended")}
    }
    private func receive(_ c:NWConnection,_ data:Data) {
        guard let peer=peers[ObjectIdentifier(c)],let fields=try? peer.wire.open(data,audio:secure && phase=="connected" && selected === peer),let op=fields.first as? String else {
            transport?.drop(c);return
        }
        let now=clock()
        if now-peer.rateStart>=1 {peer.rateStart=now;peer.allowance=300}
        peer.allowance-=1
        guard sessionAvailable() else { stop("locked");return }
        guard peer.allowance>=0, now-peer.seen<2.4 else {transport?.drop(c);return}
        peer.seen=now
        if selected == nil {
            guard now<deadline, (phase=="scan" || phase=="reconnect"),op=="hello",fields.count==2,
                  let kind=fields[1] as? String, ["iPhone","iPad","Android","Browser"].contains(kind) else {
                transport?.drop(c);return
            }
            selected=peer;phone=kind
            if phase=="reconnect" { activate(peer);return }
            phase="confirm";deadline=now+30;qr=""
            requestID=UUID().uuidString
            match=String(Int.random(in:1000...9999))
            send(peer,["match",match]);return
        }
        if op == "pcm", selected === peer, secure, phase == "connected", fields.count == 2, let pcm = fields[1] as? Data {
            receiveAudio(pcm, now)
            return
        }
        guard selected === peer,fields.count==4,let stamp=fields[1] as? Double,stamp.isFinite,
              stamp>=0, stamp>=peer.lastStamp,let x=fields[2] as? Double,let y=fields[3] as? Double,
              abs(x)<=600,abs(y)<=600 else {transport?.drop(c);return}
        // Old bursts following a stall must never replay, even if TCP remained open.
        let offset=now-stamp/1000
        let base=min(peer.base ?? offset,offset)
        guard offset-base<0.35 else { transport?.drop(c);return }
        peer.base=base;peer.lastStamp=stamp
        if op=="bye" {stop("ended");return}
        if op=="ping" {send(peer,["pong"]);return}
        // A paired phone can draw attention to the Mac setup action only.
        // This packet can never start provisioning, recording, or a listener.
        if op == "requestVoice", !secure, phase == "connected", x == 0, y == 0 {
            voiceRequested = true
            lastInput = now
            return
        }
        if op=="wheelSpeed" {
            guard phase=="connected", y==0, Self.validSpeed(x) else {transport?.drop(c);return}
            if wheelSpeed != x {
                wheelSpeed=x
                preferences?.set(x,forKey:Self.wheelKey)
            }
            lastInput=now
            return
        }
        if secure, phase == "connected", x == 0, y == 0, ["voiceStart","voiceEnd","voiceCancel","voiceHold"].contains(op) {
            lastInput = now
            voiceCommand(op, peer, now)
            return
        }
        let pointer = ["tap","right","move","down","up","scroll"].contains(op)
        let gesture = x == 0 && y == 0 && PadGesture(rawValue:op) != nil
        guard phase=="connected", pointer || gesture else {transport?.drop(c);return}
        lastInput=now
        output.send(op,x:x,y:y)
        // Acknowledge receipt only, not an assertion that macOS changed Spaces.
        if gesture { send(peer,["received",op]) }
    }
    private func clearVoice() {
        voiceID = nil
        audio = Data()
        processing = false; awaitingRelease = false
        peak = 0
    }
    private func abortVoice(_ code: String? = nil) {
        guard voiceID != nil else { return }
        clearVoice()
        cancelVoice?()
        if let code, let selected { send(selected,["voice", code]) }
    }

    private func voiceCommand(_ op: String, _ peer: Peer, _ now: Double) {
        switch op {
        case "voiceStart":
            guard voiceID == nil, let beginVoice, finishVoice != nil, output.permitted else {
                send(peer,["voice","busy"]); return
            }
            let id = UUID()
            voiceID = id; voiceStart = now; voiceLast = now
            beginVoice(approvedAPI) { [weak self,weak peer] state in
                guard let self, let peer, self.selected === peer, self.voiceID == id else { return }
                if state != "recording", state != "processing" { self.clearVoice() }
                self.send(peer,["voice",state])
            }
        case "voiceHold", "voiceEnd":
            guard voiceID != nil, !processing else { return }
            // A full buffer can wait briefly for a real finger lift. No further
            // audio may enter it, and a timer alone can never trigger a paste.
            if awaitingRelease {
                guard op == "voiceEnd", now - voiceLast < 15 else { abortVoice("limit"); return }
            } else {
                guard now - voiceLast < 1.5, now - voiceStart <= 61 else { abortVoice("cancelled"); return }
                if op == "voiceHold" { awaitingRelease = true; voiceLast = now; return }
            }
            guard audio.count >= 9600, peak > 18 else { abortVoice("empty"); return }
            processing = true; voiceLast = now
            let pcm = audio
            audio = Data()
            finishVoice?(pcm)
        // A mobile cancel already has a specific local reason. Echoing a
        // generic cancellation would overwrite it or cancel the next press.
        default: abortVoice()
        }
    }
    private func receiveAudio(_ pcm: Data, _ now: Double) {
        // A busy or cancelled session may still have a few frames in flight.
        guard voiceID != nil, !processing else { return }
        guard !awaitingRelease else { abortVoice("limit"); return }
        let age = now - voiceStart, bytes = audio.count + pcm.count
        guard age <= 61, now - voiceLast < 1.5, bytes <= 60 * 48000,
              Double(bytes) <= (age + 0.75) * 48000 else { abortVoice("limit"); return }
        if peak <= 18 {
            for i in stride(from:0,to:pcm.count,by:2) {
                let value = UInt16(pcm[i]) | (UInt16(pcm[i+1]) << 8)
                peak = max(peak,abs(Int(Int16(bitPattern:value))))
                if peak > 18 { break }
            }
        }
        voiceLast = now
        audio.append(pcm)
    }

    func tick() {
        guard running else {return}
        let now=clock()
        if !sessionAvailable() { stop("locked");return }
        if voiceID != nil {
            if processing {
                if now - voiceLast > 90 { abortVoice("failed") }
            } else if awaitingRelease {
                if now - voiceLast >= 15 { abortVoice("limit") }
            } else if now - voiceStart > 61 || now - voiceLast >= 1.5 {
                abortVoice("cancelled")
            }
        }
        if now>=nextRefresh {
            nextRefresh=now+1
            guard output.permitted else { stop("permission");return }
            guard let address,networks().contains(address) else {stop("network");return}
        }
        if phase == "securing" { return }
        if phase != "connected",now>=deadline {stop(phase=="reconnect" ? "ended" : "expired");return}
        if phase=="connected",now-lastInput>=600 {stop("idle");return}
        for peer in Array(peers.values) where now-peer.seen>=2.4 { transport?.drop(peer.socket) }
    }
    deinit { abortVoice(); timer?.cancel();transport?.stop();output.release() }
}
