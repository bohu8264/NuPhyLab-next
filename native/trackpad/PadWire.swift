import Foundation
import CryptoKit
import Network

// The QR fragment stays in the browser. A fresh challenge per WebSocket and
// independent, strictly ordered nonces prevent replay across connections.
final class PadWire {
    private let key: SymmetricKey
    let challenge: Data
    private var sent: UInt32 = 0
    private var received: UInt32 = 0
    init(_ secret: Data) {
        key = SymmetricKey(data: secret)
        challenge = Data(ChaChaPoly.Nonce())
    }
    private func nonce(_ number: UInt32) throws -> ChaChaPoly.Nonce {
        var bytes = challenge
        for i in 0..<4 { bytes[8+i] ^= UInt8(truncatingIfNeeded: number >> (8*i)) }
        return try ChaChaPoly.Nonce(data: bytes)
    }
    func seal(_ packet: [String]) throws -> Data {
        let bytes = try JSONSerialization.data(withJSONObject: packet)
        sent += 1
        let box = try ChaChaPoly.seal(bytes, using: key, nonce: nonce(0x80000000 | sent))
        return box.ciphertext + box.tag
    }
    static let audioLimit = 4096 + 1 + 16 // 2048 signed 16-bit samples, type and tag
    func open(_ data: Data, audio: Bool = false) throws -> [Any]? {
        guard data.count > 16, data.count <= (audio ? Self.audioLimit : 256), received < 0x7ffffffe else { return nil }
        received += 1
        let box = try ChaChaPoly.SealedBox(nonce: nonce(received), ciphertext: data.dropLast(16), tag: data.suffix(16))
        let message = try ChaChaPoly.open(box, using: key)
        if audio, message.first == 1, message.count > 1, !message.count.isMultiple(of:2) {
            return ["pcm",Data(message.dropFirst())]
        }
        guard message.count <= 240 else { return nil }
        return try JSONSerialization.jsonObject(with: message) as? [Any]
    }
    static func secret() -> Data { SymmetricKey(size:.bits256).withUnsafeBytes { Data($0) } }
    static func hex(_ data: Data) -> String { data.map { String(format:"%02x",$0) }.joined() }
}

struct PadAddress: Equatable {
    let name: String
    let ip: String
    let mask: UInt32
    static func number(_ value: String) -> UInt32? {
        var v = in_addr()
        guard inet_pton(AF_INET, value, &v) == 1 else { return nil }
        return UInt32(bigEndian:v.s_addr)
    }
    func permits(_ peer: String) -> Bool {
        guard let from = Self.number(peer), let local = Self.number(ip), mask != 0 else { return false }
        return (local & mask) == (from & mask)
    }
    static func available() -> [PadAddress] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }
        var found = [PadAddress]()
        for current in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let item = current.pointee
            let name = String(cString:item.ifa_name)
            guard name.hasPrefix("en"), item.ifa_flags & UInt32(IFF_UP | IFF_RUNNING) == UInt32(IFF_UP | IFF_RUNNING),
                  let addr = item.ifa_addr, addr.pointee.sa_family == AF_INET, let netmask = item.ifa_netmask else { continue }
            var chars = [CChar](repeating:0,count:Int(INET_ADDRSTRLEN))
            guard getnameinfo(addr,socklen_t(addr.pointee.sa_len),&chars,socklen_t(chars.count),nil,0,NI_NUMERICHOST)==0 else { continue }
            let ip = String(cString:chars)
            guard let n = number(ip), n >> 24 == 10 || n >> 20 == 0xac1 || n >> 16 == 0xc0a8 else { continue }
            let mask = netmask.withMemoryRebound(to:sockaddr_in.self,capacity:1) { UInt32(bigEndian:$0.pointee.sin_addr.s_addr) }
            found.append(PadAddress(name:name,ip:ip,mask:mask))
        }
        return found
    }
}
