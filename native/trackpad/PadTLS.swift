import Foundation
import Network
import Security

// Only a matching server key and a trusted chain can turn on browser capture.
// Import in memory, never modify the user's trust store or install a root.
struct PadTLS {
    let host: String
    let identity: sec_identity_t
    struct File: Decodable {
        let host, key: String
        let chain: [String]
        let address: String
    }

    static func load(_ file: URL, address: String) -> PadTLS? {
        guard let data = try? Data(contentsOf: file), data.count < 64 * 1024,
              let config = try? JSONDecoder().decode(File.self, from: data),
              config.address == address,
              config.host.range(of: #"^[a-z0-9][a-z0-9-]{0,61}[a-z0-9]\.lancert\.dev$"#,options:.regularExpression) != nil,
              let keyData = Data(base64Encoded:config.key), keyData.count == 97 else { return nil }
        let certs = config.chain.compactMap { Data(base64Encoded:$0) }.compactMap { SecCertificateCreateWithData(nil,$0 as CFData) }
        let policy = SecPolicyCreateSSL(true, config.host as CFString)
        var evaluation: SecTrust?
        guard let leaf = certs.first, certs.count == config.chain.count,
              SecTrustCreateWithCertificates(certs as CFArray, policy, &evaluation) == errSecSuccess,
              let trust = evaluation, SecTrustSetNetworkFetchAllowed(trust,false) == errSecSuccess,
              SecTrustEvaluateWithError(trust,nil) else { return nil }
        let params = [kSecAttrKeyType:kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeyClass:kSecAttrKeyClassPrivate] as CFDictionary
        guard let key = SecKeyCreateWithData(keyData as CFData, params, nil),
              let certificateKey = SecCertificateCopyKey(leaf), let publicKey = SecKeyCopyPublicKey(key),
              CFEqual(certificateKey, publicKey),
              let pair = SecIdentityCreate(nil,leaf,key),
              let identity = sec_identity_create_with_certificates(pair,certs as CFArray) else { return nil }
        return PadTLS(host:config.host,identity:identity)
    }
}

protocol PadCertificates: AnyObject {
    func endpoint(_ ip: String) -> PadTLS?
    func prepare(_ ip: String, complete: @escaping (String) -> Void)
    func cancel()
}

final class PadCertificateStore: PadCertificates {
    private let directory: URL
    private var child: Process?
    private var cached: [String:(Date, PadTLS?)] = [:]
    init(directory: URL) { self.directory = directory }

    func endpoint(_ ip: String) -> PadTLS? {
        if let (time,value) = cached[ip], abs(time.timeIntervalSinceNow) < 60 { return value }
        let file = directory.appendingPathComponent(ip).appendingPathComponent("endpoint.json")
        let value = PadTLS.load(file, address:ip)
        cached = cached.filter { abs($0.value.0.timeIntervalSinceNow) < 60 }
        cached[ip] = (Date(),value)
        return value
    }

    // Only called by a separate, confirmed Mac action. Looking at the QR page,
    // opening the app, and connecting a pointer never register an address.
    func prepare(_ ip: String, complete: @escaping (String) -> Void) {
        guard child == nil, let root = Bundle.main.resourceURL, PadAddress.number(ip) != nil else { complete("certificate"); return }
        let process = Process()
        process.executableURL = root.appendingPathComponent("runtime/node")
        process.arguments = [root.appendingPathComponent("server/pad-certificate.mjs").path, ip, directory.path, "--agree-le-v1.8"]
        process.environment = ["PATH":"/usr/bin:/bin"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] p in
            DispatchQueue.main.async {
                guard let self, self.child === p else { return }
                self.child = nil; self.cached.removeAll()
                switch p.terminationStatus {
                case 0: complete(self.endpoint(ip) == nil ? "certificate" : "")
                case 2: complete("terms")
                case 3: complete("dns")
                case 4: complete("rate")
                case 5: complete("timeout")
                default: complete("certificate")
                }
            }
        }
        child = process
        do { try process.run() } catch { child = nil; complete("certificate") }
    }
    func cancel() {
        let old = child
        child = nil; cached.removeAll()
        if let old, old.isRunning { old.terminate() }
    }
    deinit { cancel() }
}
