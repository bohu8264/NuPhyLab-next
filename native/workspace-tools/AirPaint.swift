import AppKit
import AVFoundation
import Vision
final class AirPaintTracker {
    private let request = VNDetectHumanHandPoseRequest()
    private var handler = VNSequenceRequestHandler()
    private var last: (point: CGPoint, time: Double)?

    init() { request.maximumHandCount = 1 }

    func point(in pixels: CVPixelBuffer, at time: Double) throws -> CGPoint? {
        request.maximumHandCount = 1
        try handler.perform([request], on: pixels, orientation: .up)
        guard let hand = request.results?.first,
              let tip = try? hand.recognizedPoint(.indexTip), tip.confidence >= 0.45,
              let base = try? hand.recognizedPoint(.indexMCP), base.confidence >= 0.30 else {
            last = nil
            return nil
        }
        // Leave a margin around the camera frame so a seated user can reach the outer keys.
        guard (0.09...0.91).contains(tip.location.x), (0.10...0.90).contains(tip.location.y) else {
            last=nil
            return nil
        }
        let clamp: (Double) -> Double = { min(1, max(0, $0)) }
        let point = CGPoint(x: clamp((1 - tip.location.x - 0.15) / 0.70),
                            y: clamp((1 - tip.location.y - 0.18) / 0.64))
        var output = point
        if let old = last {
            let dt = time - old.time
            let distance = hypot(point.x - old.point.x, point.y - old.point.y)
            if dt > 0 && dt < 0.16 && distance > 0.40 {
                last = nil
                return nil
            }
            if dt > 0 && dt < 0.16 {
                let cutoff = 3.3 + min(16, distance / dt * 4)
                let gain = 1 - exp(-2 * .pi * dt * cutoff)
                output = CGPoint(x: old.point.x + (point.x - old.point.x) * gain,
                                 y: old.point.y + (point.y - old.point.y) * gain)
            }
        }
        last = (output, time)
        return output
    }
}

// One serial capture/inference queue with late-frame discard. Sessions are never shared across recordings.
final class AirPaintCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private static let captureQueue = DispatchQueue(label: "local.airstudio.air-paint.capture", qos: .userInitiated)
    private var queue: DispatchQueue { Self.captureQueue }
    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let tracker = AirPaintTracker()
    private var observers = [NSObjectProtocol]()
    private var lastSample = -Double.infinity
    let report: @Sendable (String, CGPoint?) -> Void

    init(report: @escaping @Sendable (String, CGPoint?) -> Void) { self.report = report }

    func start() {
        queue.async { [self] in
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified)
                    ?? AVCaptureDevice.default(for: .video) else { report("noCamera", nil); return }
            do {
                let input = try AVCaptureDeviceInput(device: device)
                session.beginConfiguration()
                if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
                else if session.canSetSessionPreset(.vga640x480) { session.sessionPreset = .vga640x480 }
                output.alwaysDiscardsLateVideoFrames = true
                output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                guard session.canAddInput(input) else {
                    session.commitConfiguration(); report("unavailable", nil); return
                }
                session.addInput(input)
                guard session.canAddOutput(output) else {
                    session.commitConfiguration(); report("unavailable", nil); return
                }
                session.addOutput(output)
                output.setSampleBufferDelegate(self, queue: queue)
                if let connection = output.connection(with: .video), connection.isVideoMirroringSupported {
                    connection.automaticallyAdjustsVideoMirroring = false
                    connection.isVideoMirrored = false
                }
                session.commitConfiguration()
                for name in [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification,
                             AVCaptureDevice.wasDisconnectedNotification] {
                    let object: Any = name == AVCaptureDevice.wasDisconnectedNotification ? device as Any : session as Any
                    observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in
                        self?.report("interrupted", nil)
                    })
                }
                session.startRunning()
                report(session.isRunning ? "ready" : "unavailable", nil)
            } catch { report("unavailable", nil) }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastSample >= 1.0 / 35 else { return }
        lastSample = now
        let pts = CMSampleBufferGetPresentationTimeStamp(sample)
        if let clock = session.synchronizationClock, pts.isNumeric {
            let capture = CMSyncConvertTime(pts, from: clock, to: CMClockGetHostTimeClock()).seconds
            if CMClockGetTime(CMClockGetHostTimeClock()).seconds - capture > 0.18 { report("point", nil); return }
        }
        guard let pixels = CMSampleBufferGetImageBuffer(sample) else { report("point", nil); return }
        process(pixels,at:now)
    }

    func process(_ pixels:CVPixelBuffer, at now:Double) {
        do { report("point", try tracker.point(in: pixels, at: now)) }
        catch { report("point", nil) }
    }

    func stop() {
        queue.async { [self] in
            observers.forEach(NotificationCenter.default.removeObserver)
            observers.removeAll()
            output.setSampleBufferDelegate(nil, queue: nil)
            if session.isRunning { session.stopRunning() }
        }
    }
}

// Keep camera permission and frame acquisition separate from recognition and session ownership.
// Recorded public frames can exercise the same pipeline in an isolated profile.
struct AirPaintVideoSource {
    var authorization: () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for:.video) }
    var requestAccess: (@escaping @Sendable (Bool)->Void) -> Void = { AVCaptureDevice.requestAccess(for:.video,completionHandler:$0) }
    var start: (AirPaintCamera)->Void = {$0.start()}
    var stop: (AirPaintCamera)->Void = {$0.stop()}
}

@MainActor final class AirPaintController {
    var emit: (([String: Any]) -> Void)?
    var foreground: () -> Bool = { NSApp.isActive }
    private var token: String?
    private var camera: AirPaintCamera?
    private let source:AirPaintVideoSource
    init(source: AirPaintVideoSource = AirPaintVideoSource()) { self.source = source }
    private(set) var requestingPermission = false
    private var thermalObserver: NSObjectProtocol?
    func start(_ id: String) -> Bool {
        guard UUID(uuidString: id) != nil, foreground() else { return false }
        stop("interrupted")
        token = id
        switch source.authorization() {
        case .authorized: capture(id)
        case .notDetermined:
            requestingPermission = true
            source.requestAccess { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self, self.token == id else { return }
                    guard granted else { self.stop("denied"); return }
                    // TCC may deliver the decision just before the main window regains focus.
                    self.afterConsent(id, attempts: 12)
                }
            }
        default: stop("denied")
        }
        return true
    }
    private func afterConsent(_ id: String, attempts: Int) {
        guard token == id else { return }
        if foreground() { capture(id); return }
        guard attempts > 0 else { stop("interrupted"); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.afterConsent(id, attempts: attempts - 1)
        }
    }
    private func capture(_ id: String) {
        requestingPermission = false
        guard ProcessInfo.processInfo.thermalState != .critical else { stop("overload"); return }
        thermalObserver = NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    if self?.token == id && ProcessInfo.processInfo.thermalState == .critical { self?.stop("overload") }
                }
            }
        let device = AirPaintCamera { [weak self] kind, point in
            let observed = ProcessInfo.processInfo.systemUptime
            let observedMs = Date().timeIntervalSince1970 * 1000
            DispatchQueue.main.async {
                guard let self, self.token == id else { return }
                if kind == "point" || kind == "ready" {
                    guard self.foreground() else { self.stop("interrupted"); return }
                    var event: [String: Any] = ["id": id, "kind": kind]
                    if let point, ProcessInfo.processInfo.systemUptime - observed < 0.16 {
                        event["observedMs"] = observedMs
                        event["x"] = point.x
                        event["y"] = point.y
                    }
                    self.emit?(event)
                } else { self.stop(kind) }
            }
        }
        camera = device
        source.start(device)
    }
    func finish(_ id: String) { if id == token { stop() } }
    func stop(_ reason: String? = nil) {
        let old = token
        token = nil
        requestingPermission = false
        if let thermalObserver { NotificationCenter.default.removeObserver(thermalObserver) }
        thermalObserver = nil
        if let camera {source.stop(camera)}
        camera = nil
        if let reason, let old { emit?(["id": old, "kind": reason]) }
    }
}
