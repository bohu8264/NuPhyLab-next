// Isolated loopback microphone fixture. No global AX target, real microphone,
// Keychain, Lab profile, or public pasteboard.
import AppKit
import CoreImage
import CryptoKit
import Foundation
import Security
import Network
public enum AppLanguage { case zh, en }

private final class SilentPointer: PadOutput {
    var permitted = true
    var received = [String]()
    func release() {}
    func send(_ op: String, x: Double, y: Double) { received.append(op) }
}

@main struct VoiceReceiver {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let args = CommandLine.arguments
        let root = URL(fileURLWithPath:args[2],isDirectory:true)
        let cert = SecCertificateCreateWithData(nil,try Data(contentsOf:root.appendingPathComponent("cert.der")) as CFData)!
        let params = [kSecAttrKeyType:kSecAttrKeyTypeECSECPrimeRandom,kSecAttrKeyClass:kSecAttrKeyClassPrivate] as CFDictionary
        let raw = try Data(contentsOf:root.appendingPathComponent("key.bin"))
        let key = SecKeyCreateWithData(raw as CFData,params,nil)!
        let identity = SecIdentityCreate(nil,cert,key)!
        let tls = PadTLS(host:"127.0.0.1",identity:sec_identity_create_with_certificates(identity,[cert] as CFArray)!)
        let local = PadAddress(name:"lo0",ip:tls.host,mask:0xff000000)
        let page = try Data(contentsOf:URL(fileURLWithPath:args[1]))
        let pointer = SilentPointer()
        let board = NSPasteboard(name:.init("local.nuphylab.voice.pad.qa."+UUID().uuidString))
        let input = VoiceInputController(directory:root.appendingPathComponent("voice"),qa:true,featureAdded:false,insertion:VoiceInsertion(clipboard:board))
        let receiver = PhoneTrackpad(output:pointer,page:{page},networks:{[local]},preferences:nil,endpoint:{ _ in tls })
        var received = 0, locked = false, request = "", code = "", total = 0
        receiver.sessionAvailable = { !locked }
        receiver.beginVoice = { api, reply in
            precondition(!api, "no service configured")
            input.beginPhone(useAPI:api) { status in code=status;reply(status) }
        }
        receiver.finishVoice = { audio in
            total += 1; received = audio.count
            input.finishPhone(pcm:audio)
        }
        receiver.cancelVoice = { if input.phoneActive { input.cancel() } }
        var pending = Data()
        let stream = DispatchSource.makeReadSource(fileDescriptor:0,queue:.main)
        stream.setEventHandler {
            let bytes=FileHandle.standardInput.availableData
            if bytes.isEmpty {receiver.stop();board.releaseGlobally();exit(0)}
            pending.append(bytes)
            while let index=pending.firstIndex(of:10) {
                let action=String(decoding:pending[..<index],as:UTF8.self)
                pending.removeSubrange(...index)
                if action=="lock" {locked=true}
                if action=="busy" {input.canStart={false}}
                if action=="available" {input.canStart={true}}
                receiver.tick()
                var response=receiver.command(["op":action=="pointerOnly" ? "start" : action,"requestID":request,
                                               "pointerOnly":action=="pointerOnly" ? "true" : "false","address":local.ip])
                if let qr=response.removeValue(forKey:"qr") as? String, !qr.isEmpty, let b64=qr.split(separator:",").last,
                   let data=Data(base64Encoded:String(b64)),let image=CIImage(data:data),
                   let detector=CIDetector(ofType:CIDetectorTypeQRCode,context:nil,options:nil) {
                    let bg=CIImage(color:.white).cropped(to:image.extent.insetBy(dx:-32,dy:-32))
                    response["url"]=(detector.features(in:image.composited(over:bg)).first as? CIQRCodeFeature)?.messageString
                }
                request=response["requestID"] as? String ?? ""
                response["result"]=code
                response["total"]=total
                response["bytes"]=received
                response["route"]=input.asrRoute
                response["board"]=board.string(forType:.string) ?? ""
                response["actions"]=pointer.received
                response["controller"]=input.phase
                response["tempReleased"]=input.pendingAudio == nil
                FileHandle.standardOutput.write(try! JSONSerialization.data(withJSONObject:response)+Data([10]))
            }
        }
        stream.resume()
        app.run()
    }
}
