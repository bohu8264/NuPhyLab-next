// Only spawned test processes ever receive pointer events. No user window is
// focused, no system-wide monitor is installed, and listeners use loopback.
import AppKit
import CoreImage
import Foundation

final class Fixture: PadOutput {
    var permitted = true
    var cursor = CGPoint(x:160,y:200)
    var events = [[Int]]()
    let target: Process
    init(_ child: Process) { target = child }
    lazy var sink = PointerOutput(post:{ [unowned self] event in
        // Check the exact shortcuts before posting. Never switch the tester's desktop.
        if event.type == .keyDown || event.type == .keyUp || event.type == .flagsChanged {
            self.events.append([Int(event.type.rawValue),Int(event.getIntegerValueField(.keyboardEventKeycode)),Int(event.flags.rawValue)])
            return
        }
        self.cursor = event.location
        self.events.append([Int(event.type.rawValue),Int(event.location.x),Int(event.location.y),
            Int(event.getIntegerValueField(.mouseEventClickState)),Int(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)),
            Int(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2))])
        if self.target.isRunning { event.postToPid(self.target.processIdentifier) }
    }, location:{ [unowned self] in self.cursor },screens:{ [CGRect(x:0,y:0,width:1200,height:900)] })
    func release(){ sink.release() }
    func send(_ op:String,x:Double,y:Double) { sink.send(op,x:x,y:y) }
}

private final class PendingCertificate: PadCertificates {
    var reply: ((String) -> Void)?
    func endpoint(_ ip: String) -> PadTLS? { nil }
    func prepare(_ ip: String, complete: @escaping (String) -> Void) { reply = complete }
    func cancel() { reply = nil }
    func fail(_ code: String) {
        let finish = reply
        reply = nil
        finish?(code)
    }
}

@main struct TestReceiver {
    static func decode(_ url:String) -> String? {
        guard let base=url.split(separator:",").last,let bytes=Data(base64Encoded:String(base)),let image=CIImage(data:bytes),
              let detector=CIDetector(ofType:CIDetectorTypeQRCode,context:nil,options:nil) else {return nil}
        let background=CIImage(color:.white).cropped(to:image.extent.insetBy(dx:-32,dy:-32))
        let codes=detector.features(in:image.composited(over:background))
        return (codes.first as? CIQRCodeFeature)?.messageString
    }

    @MainActor static func main() throws {
        let app=NSApplication.shared
        app.setActivationPolicy(.accessory)
        if CommandLine.arguments.last == "--event-target" {
            let monitor=NSEvent.addLocalMonitorForEvents(matching:[.mouseMoved,.leftMouseUp,.leftMouseDown,.leftMouseDragged,.rightMouseDown,.rightMouseUp,.scrollWheel]) { event in
                FileHandle.standardOutput.write(Data([UInt8(event.type.rawValue)]))
                return nil
            }
            let parent=DispatchSource.makeReadSource(fileDescriptor:0,queue:.main)
            parent.setEventHandler { if let monitor { NSEvent.removeMonitor(monitor) }; exit(0) }
            parent.resume()
            app.run()
            return
        }
        let child=Process(), fromChild=Pipe(), toChild=Pipe()
        child.executableURL=Bundle.main.executableURL
        child.arguments=["--event-target"]
        child.standardOutput=fromChild
        child.standardInput=toChild
        try child.run()
        let fixture=Fixture(child)
        let data=try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1]))
        let local=PadAddress(name:"lo0",ip:"127.0.0.1",mask:0xff000000)
        precondition(local.permits("127.0.0.1") && !local.permits("10.0.0.2"))
        let privateLAN=PadAddress(name:"en0",ip:"192.168.5.10",mask:0xffffff00)
        precondition(privateLAN.permits("192.168.5.25") && !privateLAN.permits("192.168.6.25"))
        var session=true, elapsed=0.0,network=true
        var systemReceived=[Int]()
        let stream=fromChild.fileHandleForReading
        let target=DispatchSource.makeReadSource(fileDescriptor:stream.fileDescriptor,queue:.main)
        target.setEventHandler {
            let bytes=stream.availableData
            if bytes.isEmpty { exit(2) }
            systemReceived.append(contentsOf:bytes.map(Int.init))
        }
        target.resume()
        let receiver=PhoneTrackpad(output:fixture,page:{data},networks:{network ? [local] : []},clock:{ProcessInfo.processInfo.systemUptime+elapsed},preferences:nil)
        receiver.sessionAvailable={session}
        let pendingCertificate=PendingCertificate()
        receiver.certificates=pendingCertificate
        var url="", pending=Data()
        let input=DispatchSource.makeReadSource(fileDescriptor:0,queue:.main)
        input.setEventHandler {
            let chunk=FileHandle.standardInput.availableData
            if chunk.isEmpty {
                receiver.stop()
                toChild.fileHandleForWriting.closeFile()
                exit(0)
            }
            pending.append(chunk)
            while let end=pending.firstIndex(of:10) {
                let body=try! JSONSerialization.jsonObject(with:pending[..<end]) as! [String:Any]
                pending.removeSubrange(...end)
                if let v=body["session"] as? Bool {session=v}
                if let v=body["network"] as? Bool {network=v}
                if let v=body["elapsed"] as? Double {elapsed+=v}
                if let v=body["permission"] as? Bool {fixture.permitted=v}
                if let error=body["failSetup"] as? String {pendingCertificate.fail(error)}
                receiver.tick()
                var response=receiver.command(body)
                if let qr=response["qr"] as? String, !qr.isEmpty {
                    if url.isEmpty { url=decode(qr) ?? "undecoded" }
                    response["url"]=url
                }else{url=""}
                response["events"]=fixture.events
                response["osEvents"]=systemReceived
                if body["clear"] as? Bool == true {fixture.events=[];systemReceived=[]}
                let bytes=try! JSONSerialization.data(withJSONObject:response)
                FileHandle.standardOutput.write(bytes+Data([10]))
            }
        }
        input.resume()
        app.run()
    }
}
