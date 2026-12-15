import AppKit
import CoreGraphics
import IOKit.hid

import Carbon.HIToolbox

// A phone can request these six gestures only. Key codes, modifier flags,
// destinations and text never come from the network.
enum PadGesture: String {
    case zoomIn, zoomOut, nextSpace, previousSpace, missionControl, appWindows
    var shortcut: (Int, CGEventFlags) {
        switch self {
        case .zoomIn: return (kVK_ANSI_Equal, .maskCommand)
        case .zoomOut: return (kVK_ANSI_Minus, .maskCommand)
        case .nextSpace: return (kVK_RightArrow, .maskControl)
        case .previousSpace: return (kVK_LeftArrow, .maskControl)
        case .missionControl: return (kVK_UpArrow, .maskControl)
        case .appWindows: return (kVK_DownArrow, .maskControl)
        }
    }
    var zoom: Bool { self == .zoomIn || self == .zoomOut }
}

protocol PadOutput: AnyObject {
    var permitted: Bool { get }
    func release()
    func send(_ op: String, x: Double, y: Double)
}

final class PointerOutput: PadOutput {
    private var lastZoom: TimeInterval = -.infinity
    private var lastSwipe: TimeInterval = -.infinity
    private var down = false
    private var press: (time: TimeInterval, point: CGPoint, count: Int)?
    private var lastClick: (TimeInterval, CGPoint, Int)?
    private var fraction = CGPoint.zero
    private var scrollRest = CGPoint.zero
    private var lastPosition: CGPoint?
    private let post: (CGEvent) -> Void
    private let location: () -> CGPoint?
    private let screens: () -> [CGRect]
    var permitted: Bool { AXIsProcessTrusted() && IOHIDCheckAccess(kIOHIDRequestTypePostEvent) == kIOHIDAccessTypeGranted }

    init(post: @escaping (CGEvent) -> Void = { $0.post(tap: .cghidEventTap) },
         location: @escaping () -> CGPoint? = { CGEvent(source: nil)?.location },
         screens: @escaping () -> [CGRect] = {
             NSScreen.screens.compactMap { screen in
                 (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
                    .map { CGDisplayBounds($0.uint32Value) }
             }
         }) {
        self.post = post
        self.location = location
        self.screens = screens
    }
    private func mouse(_ type: CGEventType, _ at: CGPoint, right: Bool = false, clicks: Int = 1, delta: CGPoint = .zero) {
        guard let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: at,
                              mouseButton: right ? .right : .left) else { return }
        e.setIntegerValueField(.mouseEventClickState, value: Int64(clicks))
        e.setIntegerValueField(.mouseEventDeltaX, value: Int64(delta.x))
        e.setIntegerValueField(.mouseEventDeltaY, value: Int64(delta.y))
        post(e)
    }
    private func clickCount(_ at: CGPoint, _ time: TimeInterval) -> Int {
        guard let (last, point, count) = lastClick, time-last <= NSEvent.doubleClickInterval,
              hypot(point.x-at.x,point.y-at.y) < 5 else { return 1 }
        return min(3, count+1)
    }
    private func endDrag() {
        if down, let at = location() ?? lastPosition {
            mouse(.leftMouseUp, at, clicks: press?.count ?? 1)
            if let press, ProcessInfo.processInfo.systemUptime-press.time <= NSEvent.doubleClickInterval,
               hypot(press.point.x-at.x,press.point.y-at.y) < 5 {
                lastClick = press
            }
        }
        press = nil
        down = false
    }
    func release() {
        endDrag()
        fraction = .zero
        scrollRest = .zero
        lastClick = nil
        lastPosition = nil
    }
    private func gesture(_ action: PadGesture) {
        let now = ProcessInfo.processInfo.systemUptime
        guard !down, now - (action.zoom ? lastZoom : lastSwipe) >= (action.zoom ? 0.05 : 0.32) else { return }
        let (code, flags) = action.shortcut
        guard let source = CGEventSource(stateID: .privateState) else { return }
        // Construct the entire chord before posting anything. Arrow keys carry
        // their own numeric-pad / secondary-Fn bits. Replacing flags with just
        // Control loses that identity in the system shortcut dispatcher.
        func key(_ code: Int, _ isDown: Bool) -> CGEvent? {
            CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: isDown)
        }
        let modifier = flags == .maskControl ? kVK_Control : kVK_Command
        guard let modifierDown = key(modifier,true), let press = key(code,true),
              let lift = key(code,false), let modifierUp = key(modifier,false) else { return }
        press.flags.formUnion(modifierDown.flags)
        lift.flags.formUnion(modifierDown.flags)
        let chord = [modifierDown,press,lift,modifierUp]
        if action.zoom { lastZoom = now } else { lastSwipe = now }
        lastClick = nil
        // No waits or network callbacks while the modifier is down.
        for event in chord {
            event.setIntegerValueField(.eventSourceUserData, value: 0x4E565649) // Lab's ownEventMarker
            post(event)
        }
    }
    func send(_ op: String, x: Double, y: Double) {
        if let action = PadGesture(rawValue: op) {
            if x == 0, y == 0 { gesture(action) }
            return
        }
        if op == "up" { endDrag(); return }
        guard let cursor = location() else { return }
        lastPosition = cursor
        switch op {
        case "move":
            fraction.x += x
            fraction.y += y
            let dx = fraction.x.rounded(), dy = fraction.y.rounded()
            fraction.x -= dx
            fraction.y -= dy
            guard dx != 0 || dy != 0 else { return }
            let target = CGPoint(x: cursor.x + dx, y: cursor.y + dy)
            let displays = screens()
            var next = target
            if !displays.contains(where: { $0.contains(target) }) {
                guard let frame = displays.first(where: { $0.contains(cursor) }) else { return }
                next.x = min(frame.maxX - 1, max(frame.minX, target.x))
                next.y = min(frame.maxY - 1, max(frame.minY, target.y))
            }
            lastPosition = next
            mouse(down ? .leftMouseDragged : .mouseMoved, next, clicks: down ? (press?.count ?? 1) : 0,
                  delta: CGPoint(x: next.x - cursor.x, y: next.y - cursor.y))
        case "scroll" where !down:
            lastClick = nil
            scrollRest.x += x
            scrollRest.y += y
            let dx = scrollRest.x.rounded(), dy = scrollRest.y.rounded()
            scrollRest.x -= dx
            scrollRest.y -= dy
            if (dx != 0 || dy != 0), let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                    wheelCount: 2, wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0) {
                e.location = cursor
                post(e)
            }
        case "down" where !down:
            let now = ProcessInfo.processInfo.systemUptime
            let count = clickCount(cursor,now)
            press = (now,cursor,count)
            lastClick = nil
            down = true
            mouse(.leftMouseDown, cursor, clicks: count)
        case "tap", "right":
            guard !down else { return }
            let right = op == "right", now = ProcessInfo.processInfo.systemUptime
            let count = right ? 1 : clickCount(cursor,now)
            lastClick = right ? nil : (now, cursor, count)
            mouse(right ? .rightMouseDown : .leftMouseDown, cursor, right: right, clicks: count)
            mouse(right ? .rightMouseUp : .leftMouseUp, cursor, right: right, clicks: count)
        default: break
        }
    }
}
