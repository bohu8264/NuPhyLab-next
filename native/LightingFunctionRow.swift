import Foundation
import Carbon
import IOKit.hid
import Darwin

// Both the host (keymap strings) and the HID bridge (A1 bytes) use this
// family. F4 still needs the physical factory position and a unique mapping.
enum AirLinkLightingFamily {
    static func matches(major: UInt8, revision: UInt8) -> Bool {
        major == 2 && revision >= 7
    }
    static func matches(_ version: String?) -> Bool {
        guard let parts = version?.split(separator: ".", omittingEmptySubsequences: false),
              parts.count == 4 else { return false }
        let bytes = parts.compactMap { UInt8($0) }
        return bytes.count == 4 && matches(major: bytes[0], revision: bytes[3])
    }
}

// Factory Mac F4 on Air75 V3 can send Left Command + Space as a normal
// keyboard report. Only the calibrated device can provide this visual hint.
struct LightingFactorySearch {
    struct Press {
        let command: TimeInterval
        let space: TimeInterval
    }
    private var command: UInt64?
    private var space: UInt64?
    private var emitted = false

    mutating func observe(usage: UInt32, down: Bool, ticks: UInt64) -> UInt64? {
        guard ticks != 0, usage == 0xe3 || usage == 0x2c else { return nil }
        if down {
            if usage == 0xe3 { guard command == nil else { return nil }; command = ticks }
            else { guard space == nil else { return nil }; space = ticks }
        } else {
            if usage == 0xe3 { command = nil } else { space = nil }
            if command == nil && space == nil { emitted = false }
            return nil
        }
        guard !emitted, let command, let space, command == space else { return nil }
        emitted = true
        return command
    }
}

/// Physical top-row input for reactive lights. Keyboard and consumer reports can
/// be handled by macOS before they reach a window or a session event tap.
final class LightingFunctionRow {
    // Keyboard positions normally use macOS VKs. Calculator only has a HID
    // usage, so the trigger protocol identifies it by (page << 16) | usage.
    static let calculatorPosition = 0x0c0192
    static let jisPositions = [0x070088: "KanaMode", 0x07008a: "Convert", 0x07008b: "NonConvert"]
    static let isoPositions = [0x32: "Backquote", 0x0a: "IntlBackslash"]
    // These two USB reports produce the indicated session VKs on macOS.
    // The connected keyboard's active matrix determines where the light goes.
    static let isoSessionCodes: [UInt32:Int] = [0x35: 0x32, 0x64: 0x0a]
    static let keyCodes = [122,120,99,118,96,97,98,100,101,109,103,111]
    // Carbon exposes F13 through F20. F21 through F24 have no public VK.
    static let extendedKeyCodes = [105,107,113,106,64,79,80,90]
    private static let mediaIndex: [UInt64:Int] = [
        0xc00000070:0, 0xc0000006f:1, // display brightness
        0xc0000029f:2, 0xff0100000010:2, // Mission Control
        0xc00000221:3, 0xc000002a2:3, // Spotlight or Launchpad
        0xc000000cf:4, 0xc0000007a:4, // dictation or keyboard brightness
        0x10000009b:5, 0xc00000079:5, // Focus or keyboard brightness
        0xc000000b6:6, 0xc000000cd:7, 0xc000000b5:8,
        0xc000000e2:9, 0xc000000ea:10, 0xc000000e9:11
    ]
    struct ExtendedRow {
        let location: Int
        let product: Int
        let indices: [UInt32:Int]
        let mediaPositions: [Int:Int]
        let occupiedMedia: Set<Int>
        let hasDedicatedCalculator: Bool
        let factorySearch: Bool
        let jisUsages: Set<UInt32>
        let isoLightCodes: [UInt32:Int]
        let sharedMediaPositions: Set<Int>
        // Some large boards use the same media report for a single function
        // key and a knob or touch strip. Either may light that F position in
        // any-key mode; such a report cannot activate a single-key binding.
        private static let mediaAssignments = [2:32262, 4:32264, 5:32278, 6:172, 7:174, 8:171, 9:168, 10:170, 11:169]
        func mediaPosition(_ index: Int) -> Int? {
            guard let assignment = Self.mediaAssignments[index], occupiedMedia.contains(assignment) else { return index }
            return mediaPositions[assignment]
        }

        init?(_ keyMap: [String:Any]?) {
            guard let map = keyMap, map["readOnly"] as? Bool == true, map["geometryVerified"] as? Bool == true,
                  let location = map["locationId"] as? Int, location > 0, let product = map["productId"] as? Int,
                  let defaults = map["defaults"] as? [[Int]], defaults.count == 2,
                  let active = map["active"] as? [Int], active.count == defaults[1].count else { return nil }
            var indices = [UInt32:Int]()
            var mediaCandidates = [Int:[Int]]()
            let media = Set(Self.mediaAssignments.values)
            for index in 0..<12 {
                let reference = 58 + index
                guard let position = defaults[1].firstIndex(of: reference),
                      position == defaults[1].lastIndex(of: reference) else { continue }
                let usage = active[position]
                if (104...115).contains(usage), active.firstIndex(of: usage) == active.lastIndex(of: usage) {
                    indices[UInt32(usage)] = index
                }
                if media.contains(usage) { mediaCandidates[usage, default:[]].append(index) }
            }
            let f4 = 4
            let version = map["firmwareVersion"] as? String
            let knownSearch = [0x1028, 0x1029, 0x102a].contains(product) &&
                AirLinkLightingFamily.matches(version)
            // Factory Windows layer gives the physical reference: below Esc
            // is matrix 16, between left Shift and Z is matrix 65.
            let isoUsages: Set<Int> = [0x35, 0x64]
            if product == 0x102a, active.count == 98,
               defaults[1][16] == 0x35, defaults[1][65] == 0x64,
               Set([active[16], active[65]]) == isoUsages,
               active.filter(isoUsages.contains).count == 2 {
                isoLightCodes = [UInt32(active[16]): 0x32, UInt32(active[65]): 0x0a]
            } else {
                isoLightCodes = [:]
            }
            self.jisUsages = Set(LightingFunctionRow.jisPositions.keys.compactMap { code in
                let usage = code & 0xffff
                guard product == 0x1029, let index = defaults[1].firstIndex(of:usage),
                      defaults[1].lastIndex(of:usage) == index, active[index] == usage,
                      active.firstIndex(of:usage) == index, active.lastIndex(of:usage) == index else { return nil }
                return UInt32(usage)
            })
            self.factorySearch = knownSearch && map["mode"] as? Int == 0 && active.count == 98 && defaults[0].count == 98 &&
                defaults[1].firstIndex(of: 61) == f4 && defaults[1].lastIndex(of: 61) == f4 &&
                defaults[0][f4] == 0x7e07 && active.firstIndex(of: 0x7e07) == f4 && active.lastIndex(of: 0x7e07) == f4
            self.location = location
            self.product = product
            self.indices = indices
            let unique = mediaCandidates.compactMapValues { $0.count == 1 ? $0[0] : nil }
            self.mediaPositions = unique
            self.sharedMediaPositions = Set(unique.compactMap { assignment, index in
                active.firstIndex(of:assignment) != active.lastIndex(of:assignment) ? index : nil
            })
            self.occupiedMedia = media.intersection(active)
            // NODE100 HP/LP have a physical calculator key (firmware value 178).
            let calc = defaults[1].firstIndex(of:178)
            self.hasDedicatedCalculator = [0x1036,0x1037].contains(product) && calc != nil
                && calc == defaults[1].lastIndex(of:178) && calc == active.firstIndex(of:178)
                && calc == active.lastIndex(of:178)
        }
    }

    private var manager: IOHIDManager?
    private var held: [ObjectIdentifier:Set<UInt64>] = [:]
    private var row: ExtendedRow?
    private var handler: ((Int) -> Void)?
    private var searchStates: [ObjectIdentifier: LightingFactorySearch] = [:]
    private var keyboardInterfaces = Set<UInt64>()

    private static func registryID(_ device: IOHIDDevice) -> UInt64? {
        var id: UInt64 = 0
        return IORegistryEntryGetRegistryEntryID(IOHIDDeviceGetService(device), &id) == KERN_SUCCESS ? id : nil
    }
    private var lastSearchInterface: ObjectIdentifier?
    private var lastSearchPress: LightingFactorySearch.Press?
    private var wantsFactorySearch = false
    private(set) var lastPressFactorySearch: LightingFactorySearch.Press?
    var factorySearchEnabled: Bool { wantsFactorySearch && row?.factorySearch == true && !keyboardInterfaces.isEmpty && isRunning }
    var isoEnabled: Bool { row?.isoLightCodes.isEmpty == false && !keyboardInterfaces.isEmpty && isRunning }
    private(set) var lastKeyboardAlias: Int?
    private(set) var lastPressShared = false
    private(set) var lastPressUptime: TimeInterval?
    var isRunning: Bool { manager != nil }
    func useKeyMap(_ keyMap: [String:Any]?) {
        row = ExtendedRow(keyMap)
        keyboardInterfaces.removeAll()
        // Freeze the current attachment. Another board plugged into the same
        // port must get a new read-verified keymap before it can supply F4.
        if let manager, let row, (wantsFactorySearch && row.factorySearch) || !row.isoLightCodes.isEmpty {
            for device in IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? [] {
                guard IOHIDDeviceConformsTo(device, 1, 6),
                      (IOHIDDeviceGetProperty(device, kIOHIDTransportKey as CFString) as? String) == "USB",
                      (IOHIDDeviceGetProperty(device, kIOHIDVendorIDKey as CFString) as? NSNumber)?.intValue == 0x19f5,
                      (IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? NSNumber)?.intValue == row.product,
                      (IOHIDDeviceGetProperty(device, kIOHIDLocationIDKey as CFString) as? NSNumber)?.intValue == row.location,
                      (IOHIDDeviceGetProperty(device, "VirtualHIDevice" as CFString) as? Bool) != true,
                      let id = Self.registryID(device) else { continue }
                keyboardInterfaces.insert(id)
            }
        }
        searchStates.removeAll()
        lastSearchInterface = nil
        lastSearchPress = nil
        lastPressFactorySearch = nil
    }

    func mayShare(_ code: Int) -> Bool {
        guard let index = Self.keyCodes.firstIndex(of:code) else { return false }
        return row?.sharedMediaPositions.contains(index) == true
    }

    static func position(page: UInt32, usage: UInt32, extended: [UInt32:Int] = [:]) -> Int? {
        if page == 7 {
            if (0x3a...0x45).contains(usage) { return Int(usage - 0x3a) }
            return extended[usage]
        }
        return mediaIndex[UInt64(page) << 32 | UInt64(usage)]
    }
    static func lightCode(page: UInt32, usage: UInt32, calibrated: ExtendedRow?) -> Int? {
        if page == 7, let code = calibrated?.isoLightCodes[usage] { return code }
        if page == 7, calibrated?.jisUsages.contains(usage) == true { return 0x070000 | Int(usage) }
        if page == 0x0c, usage == 0x192 {
            return calibrated?.hasDedicatedCalculator == true ? calculatorPosition : nil
        }
        guard let position = position(page:page, usage:usage, extended:calibrated?.indices ?? [:]) else { return nil }
        if page != 7, let calibrated {
            return calibrated.mediaPosition(position).map { keyCodes[$0] }
        }
        return keyCodes[position]
    }

    static func supportsMedia(vendor: Int, builtIn: Bool, keyboard: Bool) -> Bool {
        // A Bluetooth mouse can advertise both keyboard and consumer collections.
        // Its volume buttons are not evidence of an F-row position.
        vendor == 0x19f5 || (keyboard && (builtIn || vendor == 0x05ac))
    }
    private static let timebase: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom) / 1_000_000_000
    }()

    static func sessionUptime(_ stamp: UInt64, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> TimeInterval {
        let seconds = Double(stamp) / 1_000_000_000
        let scaled = Double(stamp) * timebase
        let distance = abs(scaled - now)
        return distance < 15 && distance < abs(seconds - now) ? scaled : seconds
    }

    @discardableResult func start(keyMap: [String:Any]? = nil, factorySearch: Bool = false, pressed: @escaping (Int) -> Void) -> Bool {
        stop()
        guard IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted else { return false }
        let hid = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let devices: [[String:Int]] = [
            [kIOHIDDeviceUsagePageKey:1, kIOHIDDeviceUsageKey:6],
            // NuPhy's consumer and system-control collections can have their
            // own HID device, separate from its boot-keyboard interface.
            [kIOHIDVendorIDKey:0x19f5, kIOHIDDeviceUsagePageKey:12, kIOHIDDeviceUsageKey:1],
            [kIOHIDVendorIDKey:0x19f5, kIOHIDDeviceUsagePageKey:1, kIOHIDDeviceUsageKey:0x80]
        ]
        IOHIDManagerSetDeviceMatchingMultiple(hid, devices as CFArray)
        var usages = Array(Self.mediaIndex.keys) + [0xc00000192]
        usages += (0x3a...0x45).map { 0x700000000 + UInt64($0) }
        usages += (104...115).map { 0x700000000 + UInt64($0) }
        usages += Self.jisPositions.keys.map { 0x700000000 + UInt64($0 & 0xffff) }
        usages += Self.isoSessionCodes.keys.map { 0x700000000 + UInt64($0) }
        if factorySearch { usages += [0x7000000e3,0x70000002c] }
        let elements = usages.map { [kIOHIDElementUsagePageKey:Int($0 >> 32), kIOHIDElementUsageKey:Int($0 & 0xffffffff)] }
        IOHIDManagerSetInputValueMatchingMultiple(hid, elements as CFArray)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterInputValueCallback(hid, { context, result, _, value in
            guard let context, result == kIOReturnSuccess else { return }
            Unmanaged<LightingFunctionRow>.fromOpaque(context).takeUnretainedValue().receive(value)
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(hid, { context, _, _, device in
            guard let context else { return }
            let observer = Unmanaged<LightingFunctionRow>.fromOpaque(context).takeUnretainedValue()
            let identity = ObjectIdentifier(device)
            observer.held.removeValue(forKey: identity)
            observer.searchStates.removeValue(forKey: identity)
            if let id = LightingFunctionRow.registryID(device) { observer.keyboardInterfaces.remove(id) }
        }, context)
        // Open without seizing the keyboard. Input Monitoring was preflighted.
        guard IOHIDManagerOpen(hid, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else {
            IOHIDManagerClose(hid, IOOptionBits(kIOHIDOptionsTypeNone)); return false
        }
        wantsFactorySearch = factorySearch
        handler = pressed
        manager = hid
        useKeyMap(keyMap)
        IOHIDManagerScheduleWithRunLoop(hid, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        return true
    }
    private func receive(_ value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        let device = IOHIDElementGetDevice(element)
        let page = IOHIDElementGetUsagePage(element), usage = IOHIDElementGetUsage(element)
        let identity = ObjectIdentifier(device)
        let token = UInt64(page) << 32 | UInt64(usage)
        guard IOHIDValueGetLength(value) <= MemoryLayout<Int>.size else { return }
        if page == 7 && (usage == 0xe3 || usage == 0x2c) {
            // Never use a global modifier state to infer the origin. Match both
            // values on this one USB keyboard interface; listen without seizing.
            guard factorySearchEnabled, !IsSecureEventInputEnabled(),
                  let id = Self.registryID(device), keyboardInterfaces.contains(id) else {
                searchStates.removeValue(forKey: identity)
                return
            }
            // Both values came from boot-keyboard report 0 during the measured
            // factory press. A nearby timestamp, even a single tick later, is
            // a different report. Element iteration order is not significant.
            guard IOHIDElementGetReportID(element) == 0,
                  let stamp = searchStates[identity, default: LightingFactorySearch()].observe(
                    usage: usage, down: IOHIDValueGetIntegerValue(value) != 0, ticks: IOHIDValueGetTimeStamp(value)) else { return }
            let uptime = Double(stamp) * Self.timebase
            let press = LightingFactorySearch.Press(command: uptime, space: uptime)
            let extraModifiers: CGEventFlags = [.maskAlternate, .maskShift, .maskControl]
            guard CGEventSource.flagsState(.combinedSessionState).intersection(extraModifiers).isEmpty else { return }
            if let previous = lastSearchPress, lastSearchInterface != identity,
               abs(previous.command - press.command) < 0.001, abs(previous.space - press.space) < 0.001 { return }
            lastSearchInterface = identity
            lastSearchPress = press
            lastPressFactorySearch = press
            lastKeyboardAlias = nil
            lastPressShared = true
            lastPressUptime = max(press.command, press.space)
            handler?(Self.keyCodes[3])
            return
        }
        guard IOHIDValueGetIntegerValue(value) != 0 else {
            held[identity]?.remove(token); return
        }
        guard held[identity, default: []].insert(token).inserted,
              !IsSecureEventInputEnabled(),
              (IOHIDDeviceGetProperty(device, "Transport" as CFString) as? String)?.lowercased() != "virtual",
              (IOHIDDeviceGetProperty(device, "VirtualHIDevice" as CFString) as? Bool) != true else { return }
        let vendor = (IOHIDDeviceGetProperty(device, kIOHIDVendorIDKey as CFString) as? NSNumber)?.intValue ?? 0
        if page != 7 {
            let builtIn = (IOHIDDeviceGetProperty(device, kIOHIDBuiltInKey as CFString) as? NSNumber)?.boolValue == true
            guard Self.supportsMedia(vendor: vendor, builtIn: builtIn, keyboard: IOHIDDeviceConformsTo(device,1,6)) else { return }
        }
        var calibrated: ExtendedRow?
        if let row, vendor == 0x19f5,
           (IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? NSNumber)?.intValue == row.product,
           (IOHIDDeviceGetProperty(device, kIOHIDLocationIDKey as CFString) as? NSNumber)?.intValue == row.location {
            calibrated = row
        }
        guard let code = Self.lightCode(page:page, usage:usage, calibrated:calibrated) else { return }
        let isoAlias = page == 7 ? Self.isoSessionCodes[usage] : nil
        if isoAlias != nil {
            guard let id = Self.registryID(device), keyboardInterfaces.contains(id) else { return }
        }
        lastPressFactorySearch = nil
        lastPressShared = page != 7 && Self.keyCodes.firstIndex(of:code).map { calibrated?.sharedMediaPositions.contains($0) == true } == true
        lastKeyboardAlias = page == 7 && (104...111).contains(usage) ? Self.extendedKeyCodes[Int(usage - 104)] : isoAlias
        let timestamp = IOHIDValueGetTimeStamp(value)
        lastPressUptime = timestamp == 0 ? nil : Double(timestamp) * Self.timebase
        handler?(code)
    }
    func stop() {
        if let manager {
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        manager = nil
        held.removeAll()
        wantsFactorySearch = false
        useKeyMap(nil)
        handler = nil
        lastKeyboardAlias = nil
        lastPressShared = false
        lastPressUptime = nil
    }
    deinit { stop() }
}

/// Match corresponding reports from the two native layers, in either delivery
/// order. Repeated taps from a single source remain distinct. F13/F14/F15 VKs
/// collide with Print/Scroll/Pause, so prefer the calibrated device's report.
final class LightingRowPresses {
    private struct Press {
        let code: Int
        let alias: Int?
        let time: TimeInterval
        let fallback: DispatchWorkItem?
        func matches(_ code: Int, _ time: TimeInterval, tolerance: TimeInterval) -> Bool {
            (self.code == code || alias == code) && abs(self.time - time) <= tolerance
        }
    }
    private let tolerance: TimeInterval
    init(tolerance: TimeInterval = 0.025) { self.tolerance = tolerance }
    private var hardware: [Press] = []
    private var session: [Press] = []

    func physical(code: Int, alias: Int?, time: TimeInterval) -> Bool {
        if let index = session.firstIndex(where: { press in
            press.matches(code, time, tolerance: tolerance) || alias.map { press.matches($0, time, tolerance: tolerance) } == true
        }) {
            let old = session.remove(at: index)
            old.fallback?.cancel()
            return old.fallback != nil
        }
        if hardware.count >= 32 { hardware.removeFirst() }
        hardware.append(Press(code: code, alias: alias, time: time, fallback: nil))
        return true
    }
    // Hold only the two candidate session events. If a fallback already fired
    // during a stalled run loop, keep the ordinary pair instead of adding F4.
    func replaceFactoryAliases(_ press: LightingFactorySearch.Press) -> Bool {
        let components = [(55, press.command), (49, press.space)]
        guard components.allSatisfy({ code, stamp in
            !session.contains { $0.matches(code, stamp, tolerance: tolerance) && $0.fallback == nil }
        }) else { return false }
        for (code, stamp) in components { _ = physical(code: code, alias: nil, time: stamp) }
        return true
    }

    func session(code: Int, time: TimeInterval, waitForHID: Bool = false, deliver: @escaping () -> Void) {
        if let index = hardware.firstIndex(where: { $0.matches(code, time, tolerance: tolerance) }) {
            hardware.remove(at: index); return
        }
        if session.count >= 32 {
            // Don't discard a real Print/Scroll/Pause tap under load.
            session.first?.fallback?.perform()
            session.removeFirst()
        }
        if waitForHID || [105,107,113].contains(code) {
            let pending = DispatchWorkItem { [weak self] in
                guard let self, let index = self.session.firstIndex(where: { $0.code == code && $0.time == time }) else { return }
                self.session[index] = Press(code: code, alias: nil, time: time, fallback: nil)
                deliver()
            }
            session.append(Press(code: code, alias: nil, time: time, fallback: pending))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.025, execute: pending)
        } else {
            session.append(Press(code: code, alias: nil, time: time, fallback: nil))
            deliver()
        }
    }
    func clear() {
        session.forEach { $0.fallback?.cancel() }
        session.removeAll()
        hardware.removeAll()
    }
}
