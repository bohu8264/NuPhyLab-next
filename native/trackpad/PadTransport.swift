import Foundation
import Network

// A tiny, separate static origin. Never forward a request to the Lab service.
final class PadTransport {
    private let address: PadAddress
    private let page: Data
    private let secure: PadTLS?
    private var host: String { secure?.host ?? address.ip }
    private var limit: Int { secure == nil ? 256 : PadWire.audioLimit }
    private var http: NWListener?
    private var webSocket: NWListener?
    private var requests: [ObjectIdentifier:NWConnection] = [:]
    private var peers: [ObjectIdentifier:NWConnection] = [:]
    private var budget = 24
    private var replenish = ProcessInfo.processInfo.systemUptime
    var onReady: ((String,UInt16) -> Void)?
    var onFailure: (() -> Void)?
    var onOpen: ((NWConnection,String) -> Void)?
    var onData: ((NWConnection,Data) -> Void)?
    var onClose: ((NWConnection) -> Void)?
    init(address: PadAddress, page: Data, secure: PadTLS? = nil) {
        self.secure = secure
        self.address = address
        self.page = page
    }
    private func params() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let tls = secure.map { config in
            let options = NWProtocolTLS.Options()
            sec_protocol_options_set_min_tls_protocol_version(options.securityProtocolOptions, .TLSv12)
            sec_protocol_options_set_local_identity(options.securityProtocolOptions, config.identity)
            return options
        }
        let params = NWParameters(tls:tls,tcp:tcp)
        params.requiredLocalEndpoint = .hostPort(host:.init(address.ip),port:.any)
        return params
    }
    func start() throws {
        let server = try NWListener(using:params())
        http = server
        server.stateUpdateHandler = { [weak self,weak server] state in
            guard let self, let server, self.http === server else { return }
            switch state {
            case .ready:
                guard let port = server.port else { self.onFailure?();return }
                let origin = (self.secure == nil ? "http://" : "https://") + "\(self.host):\(port.rawValue)"
                do { try self.openSocket(origin) } catch { self.onFailure?() }
            case .failed,.waiting:self.onFailure?()
            default:break
            }
        }
        server.newConnectionHandler = { [weak self] c in
            guard let self, self.http != nil, self.permit(c) != nil, self.requests.count < 6 else { c.cancel();return }
            self.serve(c)
        }
        server.start(queue:.main)
    }
    private func permit(_ c:NWConnection) -> String? {
        let now = ProcessInfo.processInfo.systemUptime
        if now-replenish > 10 { replenish = now; budget = 24 }
        guard budget > 0, case let .hostPort(host,_) = c.endpoint, case let .ipv4(ip) = host else { return nil }
        let peer = ip.rawValue.map(String.init).joined(separator:".")
        guard address.permits(peer) else { return nil }
        budget -= 1
        return peer
    }
    private func serve(_ c:NWConnection) {
        let id = ObjectIdentifier(c)
        requests[id] = c
        c.start(queue:.main)
        DispatchQueue.main.asyncAfter(deadline:.now()+4) { [weak self, weak c] in
            if let c { c.cancel(); self?.requests.removeValue(forKey:ObjectIdentifier(c)) }
        }
        read(c,Data())
    }
    private func read(_ c:NWConnection,_ previous:Data) {
        c.receive(minimumIncompleteLength:1,maximumLength:8192-previous.count) { [weak self,weak c] bytes,_,complete,error in
            guard let c, let self, let port = self.http?.port, let bytes, error == nil else { c?.cancel();return }
            let data = previous + bytes
            guard data.range(of:Data("\r\n\r\n".utf8)) != nil else {
                if data.count < 8192 && !complete { self.read(c,data) } else { c.cancel() }
                return
            }
            let lines = String(decoding:data,as:UTF8.self).components(separatedBy:"\r\n")
            let hosts = lines.filter { $0.lowercased().hasPrefix("host:") }
            guard lines.first == "GET / HTTP/1.1", hosts.count == 1,
                  hosts[0].dropFirst(5).trimmingCharacters(in:.whitespaces) == "\(self.host):\(port.rawValue)" else {
                self.requests.removeValue(forKey:ObjectIdentifier(c)); c.cancel(); return
            }
            let socketScheme = self.secure == nil ? "ws" : "wss"
            let microphone = self.secure == nil ? "()" : "(self)"
            let headers = ["HTTP/1.1 200 OK","Permissions-Policy: camera=(), geolocation=(), microphone=\(microphone)","Connection: close","Content-Type: text/html; charset=utf-8",
                           "Content-Length: \(self.page.count)","Cache-Control: no-store","Referrer-Policy: no-referrer",
                           "X-Content-Type-Options: nosniff","X-Frame-Options: DENY",
                           "Content-Security-Policy: default-src 'none'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'; script-src 'unsafe-inline' blob:; worker-src blob:; style-src 'unsafe-inline'; connect-src \(socketScheme)://\(self.host):\(self.webSocket?.port?.rawValue ?? 0)"]
            let response = Data((headers.joined(separator:"\r\n")+"\r\n\r\n").utf8)+self.page
            c.send(content:response,contentContext:.finalMessage,isComplete:true,completion:.contentProcessed { [weak self, weak c] _ in
                if let c { self?.requests.removeValue(forKey:ObjectIdentifier(c));c.cancel() }
            })
        }
    }
    private func openSocket(_ origin:String) throws {
        guard webSocket == nil else { return }
        let options = NWProtocolWebSocket.Options()
        options.autoReplyPing = true
        options.maximumMessageSize = limit
        options.setClientRequestHandler(.main) { protocols, headers in
            let origins = headers.filter { $0.name.lowercased()=="origin" }
            let ok = protocols == ["nuphy-pad-v1"] && origins.count == 1 && origins.first?.value == origin
            return .init(status:ok ? .accept : .reject,subprotocol:ok ? "nuphy-pad-v1" : nil,additionalHeaders:nil)
        }
        let params = params()
        params.defaultProtocolStack.applicationProtocols.insert(options,at:0)
        let server = try NWListener(using:params)
        webSocket = server
        server.stateUpdateHandler = { [weak self,weak server] state in
            guard let self, let server, self.webSocket === server else { return }
            switch state {
            case .ready:
                if let port = server.port { self.onReady?(origin,port.rawValue) } else { self.onFailure?() }
            case .failed,.waiting:self.onFailure?()
            default:break
            }
        }
        server.newConnectionHandler = { [weak self] c in
            guard let self, self.webSocket != nil, let ip = self.permit(c), self.peers.count < 4 else { c.cancel(); return }
            self.peers[ObjectIdentifier(c)] = c
            c.stateUpdateHandler = { [weak self, weak c] state in
                guard let self, let c, self.peers[ObjectIdentifier(c)] != nil else { return }
                switch state {
                case .ready:self.onOpen?(c,ip);self.receive(c)
                case .failed,.cancelled,.waiting:self.drop(c)
                default:break
                }
            }
            c.start(queue:.main)
            DispatchQueue.main.asyncAfter(deadline:.now()+4) { [weak self,weak c] in
                guard let c, case .ready = c.state else { if let c { self?.drop(c) }; return }
            }
        }
        server.start(queue:.main)
    }
    private func receive(_ c:NWConnection) {
        guard peers[ObjectIdentifier(c)] != nil else {return}
        c.receiveMessage { [weak self,weak c] data,ctx,complete,error in
            guard let self,let c,self.peers[ObjectIdentifier(c)] != nil else {return}
            let meta = ctx?.protocolMetadata(definition:NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
            guard error == nil, complete, meta?.opcode == .binary, let data, data.count <= self.limit else { self.drop(c);return }
            self.onData?(c,data)
            self.receive(c)
        }
    }
    func send(_ c:NWConnection, _ data:Data) {
        let ctx = NWConnection.ContentContext(identifier:"pad", metadata:[NWProtocolWebSocket.Metadata(opcode:.binary)])
        c.send(content:data,contentContext:ctx,isComplete:true,completion:.contentProcessed { [weak self,weak c] error in
            if error != nil, let c { self?.drop(c) }
        })
    }
    // Retire input immediately, but give an approved phone a chance to learn
    // that a user stop/lock is final instead of retrying for another 25 s.
    func finish(_ c:NWConnection, _ data:Data) {
        guard peers.removeValue(forKey:ObjectIdentifier(c)) != nil else { return }
        let ctx = NWConnection.ContentContext(identifier:"end",metadata:[NWProtocolWebSocket.Metadata(opcode:.binary)])
        c.send(content:data,contentContext:ctx,isComplete:true,completion:.contentProcessed { _ in c.cancel() })
        DispatchQueue.main.asyncAfter(deadline:.now()+1) { [weak c] in c?.cancel() }
    }
    func drop(_ c:NWConnection) {
        guard peers.removeValue(forKey:ObjectIdentifier(c)) != nil else { return }
        c.cancel()
        onClose?(c)
    }
    func closePage() {
        http?.cancel(); http = nil
        for c in requests.values { c.cancel() }
        requests.removeAll()
    }
    func stop() {
        closePage()
        webSocket?.cancel(); webSocket = nil
        for c in peers.values { c.cancel() }
        peers.removeAll()
    }
    deinit { stop() }
}
