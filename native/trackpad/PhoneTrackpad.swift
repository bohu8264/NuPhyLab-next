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
    var running: Bool { transport != nil }
    init(output:PadOutput = PointerOutput(),
         page:@escaping ()->Data? = {
             guard let root = Bundle.main.resourceURL else { return nil }
             return try? Data(contentsOf:root.appendingPathComponent("ui/dist/phone-trackpad.html"))
         }, networks:@escaping ()->[PadAddress] = PadAddress.available,
         clock:@escaping ()->Double = { ProcessInfo.processInfo.systemUptime },
         preferences:UserDefaults? = .standard) {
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
        return ["phase":phase,"reason":message,"permission":output.permitted,
                "networks":available.map(\.ip),"address":address?.ip ?? "","peer":selected?.ip ?? "",
                "device":phone,"qr":phase=="scan" ? qr : "","code":match,"requestID":requestID,
                "seconds":max(0,Int(ceil(deadline-clock())))]
    }
    func command(_ body:[String:Any]) -> [String:Any] {
        switch body["op"] as? String {
        case "start" where !running:start(body["address"] as? String)
        case "stop":stop()
        case "accept","deny":
            guard phase=="confirm", let peer=selected, body["requestID"] as? String == requestID else { break }
            guard body["op"] as? String == "accept", clock()<deadline, sessionAvailable(),output.permitted else {
                stop("denied");break
            }
            // Retire the QR and static page. Only this tab receives the new reconnect key.
            secret=PadWire.secret()
            transport?.closePage()
            for other in Array(peers.values) where other !== peer { transport?.drop(other.socket) }
            activate(peer)
        default:break
        }
        return status()
    }
    private func start(_ requested:String?) {
        guard output.permitted else { message="permission";return }
        guard sessionAvailable() else { message="locked";return }
        guard let ip=networks().first(where:{requested == nil || $0.ip == requested}) else {message="network";return}
        guard let data=page(),!data.isEmpty else { message="page";return }
        let link=PadTransport(address:ip,page:data)
        transport=link;address=ip;phase="starting";message="";deadline=clock()+10
        secret=PadWire.secret()
        link.onReady={ [weak self] origin,port in
            guard let self,self.phase=="starting" else {return}
            let url="\(origin)/#\(port).\(PadWire.hex(self.secret))"
            guard let png=self.image(url) else {self.stop("page");return}
            self.qr=png;self.phase="scan";self.deadline=self.clock()+120
        }
        link.onFailure={ [weak self] in self?.stop("network") }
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
    func stop(_ reason:String = "") {
        guard running || reason.isEmpty else { return }
        output.release()
        timer?.cancel();timer=nil
        if let selected, let final = try? selected.wire.seal(["stop"]) {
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
        send(peer,["ready",PadWire.hex(secret),String(wheelSpeed)])
    }
    private func closed(_ c:NWConnection) {
        guard let peer=peers.removeValue(forKey:ObjectIdentifier(c)), selected === peer else { return }
        output.release()
        selected=nil
        if phase=="connected" {phase="reconnect";deadline=clock()+25}
        else {stop("ended")}
    }
    private func receive(_ c:NWConnection,_ data:Data) {
        guard let peer=peers[ObjectIdentifier(c)],let fields=try? peer.wire.open(data),let op=fields.first as? String else {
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
        if op=="wheelSpeed" {
            guard phase=="connected", y==0, Self.validSpeed(x) else {transport?.drop(c);return}
            if wheelSpeed != x {
                wheelSpeed=x
                preferences?.set(x,forKey:Self.wheelKey)
            }
            lastInput=now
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
    func tick() {
        guard running else {return}
        let now=clock()
        if !sessionAvailable() { stop("locked");return }
        if now>=nextRefresh {
            nextRefresh=now+1
            guard output.permitted else { stop("permission");return }
            guard let address,networks().contains(address) else {stop("network");return}
        }
        if phase != "connected",now>=deadline {stop(phase=="reconnect" ? "ended" : "expired");return}
        if phase=="connected",now-lastInput>=600 {stop("idle");return}
        for peer in Array(peers.values) where now-peer.seen>=2.4 { transport?.drop(peer.socket) }
    }
    deinit { timer?.cancel();transport?.stop();output.release() }
}
