// Air75 V3 / Kick75 user-space HID bridge. No firmware or session-key setters.
// Keymap writes are limited to journaled factory function-key leases with full restoration.
// Build with scripts/build-native.mjs (shares the function-row observer with the host).
import Foundation
import CryptoKit
import func Carbon.IsSecureEventInputEnabled
import IOKit
import IOKit.hid
import CoreGraphics
import AppKit
import ApplicationServices
import Darwin
import IOKit.hidsystem

// Bluetooth exposes ordinary keyboard/consumer reports, not the S4 RGB pipe.
// Enumeration does not open HID. Temporary OS key translation is managed by
// KeyAdaptation, separately from the keyboard's firmware/keymap and RGB pipe.
final class BluetoothKeyboard {
    static func matches(_ p: [String:Any]) -> Bool {
        guard (p["VendorID"] as? NSNumber)?.intValue == 2007,
              (p["ProductID"] as? NSNumber)?.intValue == 0,
              ["Bluetooth", "Bluetooth Low Energy"].contains(p["Transport"] as? String ?? ""),
              (p["Manufacturer"] as? String)?.lowercased() == "nuphy",
              let product = p["Product"] as? String else { return false }
        return product.range(of: "^(NuPhy )?Air75 V3(-[123])?$", options: .regularExpression) != nil
    }
    static func identities() -> [[String:Any]] {
        var found = [String:[String:Any]]()
        let manager=IOHIDManagerCreate(kCFAllocatorDefault,IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager,[kIOHIDPrimaryUsagePageKey:1,kIOHIDPrimaryUsageKey:6] as CFDictionary)
        // CopyDevices enumerates without opening the HID device or registering
        // input callbacks. Service clients omit the Bluetooth manufacturer.
        for device in IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? [] {
            var properties = [String:Any]()
            for key in ["VendorID","ProductID","Transport","Manufacturer","Product"] {
                properties[key] = IOHIDDeviceGetProperty(device,key as CFString)
            }
            var registry: UInt64=0
            guard Self.matches(properties), IORegistryEntryGetRegistryEntryID(IOHIDDeviceGetService(device),&registry)==KERN_SUCCESS else { continue }
            let location = IOHIDDeviceGetProperty(device,"LocationID" as CFString) as? NSNumber
            let group = location?.uint64Value ?? 0
            let identity = group > 0 ? "location-\(group)" : "service-\(registry)"
            found[identity] = ["id":String(registry),"locationId":UInt32(truncatingIfNeeded:group)]
        }
        return found.values.sorted { ($0["id"] as? String ?? "") < ($1["id"] as? String ?? "") }
    }
    func snapshot() -> [String:Any] {
        ["devices":Self.identities().map { ["id":$0["id"]!,"model":"Air75 V3","transport":"bluetooth"] }]
    }
}
final class KeyAdaptation {
    private var client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
    private let journal: URL
    private let property = "UserKeyMapping" as CFString
    private let src = "HIDKeyboardModifierMappingSrc", dst = "HIDKeyboardModifierMappingDst"
    init(journal: URL) { self.journal = journal }
    private func services() -> [IOHIDServiceClient] {
        let locations=Set(BluetoothKeyboard.identities().compactMap{$0["locationId"] as? UInt32}.filter{$0 != 0})
        return (IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] ?? []).filter {
            let transport=IOHIDServiceClientCopyProperty($0,"Transport" as CFString) as? String ?? ""
            if transport == "USB" {return USBKeyboardModel.identify(vendor:Int(number($0,"VendorID")),product:Int(number($0,"ProductID"))) != nil}
            let product=IOHIDServiceClientCopyProperty($0,"Product" as CFString) as? String ?? ""
            return ["Bluetooth","Bluetooth Low Energy"].contains(transport) && number($0,"VendorID")==2007 && number($0,"ProductID")==0 &&
                product.range(of:"^(NuPhy )?Air75 V3(-[123])?$",options:.regularExpression) != nil &&
                locations.contains(UInt32(truncatingIfNeeded:number($0,"LocationID")))
        }
    }
    private func targetServices(_ command:[String:Any]) throws -> [IOHIDServiceClient] {
        if command["transport"] as? String == "bluetooth" {
            let devices=BluetoothKeyboard.identities()
            guard devices.count==1,let location=devices[0]["locationId"] as? UInt32,location>0 else {
                throw failure("DEVICE_NOT_FOUND","请只连接要适配的一把 Air75 V3 蓝牙键盘。")
            }
            // macOS sign-extends the service's 32-bit location, while the HID
            // device reports it unsigned. Compare the same 32-bit identity.
            return services().filter { UInt32(truncatingIfNeeded:number($0,"LocationID"))==location &&
                IOHIDServiceClientCopyProperty($0,"Transport" as CFString) as? String != "USB" }
        }
        guard command["transport"] == nil,let location=command["locationId"] as? UInt64,location>0 else {
            throw failure("KEY_MAPPING_INVALID","按键适配参数无效。")
        }
        return services().filter { number($0,"LocationID")==location &&
            IOHIDServiceClientCopyProperty($0,"Transport" as CFString) as? String == "USB" }
    }
    static let keycapUsages:[UInt64] = [0xc00000070,0xc0000006f,0xff0100000010,0xc00000221,0xc000000cf,0x10000009b,0xc000000b6,0xc000000cd,0xc000000b5,0xc000000e2,0xc000000ea,0xc000000e9]
    static func validMappings(_ rows:[[String:UInt64]],bluetooth:Bool,keycaps:Bool=false) -> Bool {
        let src="HIDKeyboardModifierMappingSrc",dst="HIDKeyboardModifierMappingDst"
        return rows.count<=12 && Set(rows.compactMap{$0[src]}).count==rows.count && rows.allSatisfy { row in
            guard let source=row[src],let target=row[dst] else{return false}
            if keycaps {
                guard (0x700000068...0x700000073).contains(source) else{return false}
                return keycapUsages[Int(source-0x700000068)]==target
            }
            guard (0x70000003a...0x700000045).contains(target) else{return false}
            if bluetooth {return source==target+46} // F13–F24 → corresponding F1–F12 only.
            let allowed:Set<UInt64>=[0x700000069,0x70000006a,0xc000000b6,0xc000000cd,0xc000000b5,0xc000000e2,0xc000000ea,0xc000000e9,0xc0000029f,0xc000000cf,0x10000009b]
            return source==target+46 || allowed.contains(source)
        }
    }
    static func serviceAcceptsSource(_ source:UInt64, conforms:(UInt32,UInt32)->Bool) -> Bool {
        switch UInt32(source >> 32) {
        case 7: return conforms(1,6)
        case 12: return conforms(12,1)
        case 1: return conforms(1,0x80) // System Control, including Do Not Disturb.
        default: return false
        }
    }
    private func number(_ service: IOHIDServiceClient, _ key: String) -> UInt64 {
        (IOHIDServiceClientCopyProperty(service,key as CFString) as? NSNumber)?.uint64Value ?? 0
    }
    private func id(_ service: IOHIDServiceClient) -> String {
        String((IOHIDServiceClientGetRegistryID(service) as? NSNumber)?.uint64Value ?? 0)
    }
    private func sessionStillExists(_ registry: String) -> Bool {
        // A failed inventory or temporarily missing Bluetooth metadata is not
        // evidence that a service disappeared. Retain its recovery record.
        guard let all = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] else { return true }
        return all.contains(where:{id($0)==registry})
    }
    private func mappings(_ service: IOHIDServiceClient) throws -> [[String:UInt64]] {
        guard let raw = IOHIDServiceClientCopyProperty(service,property) else { return [] }
        guard let list = raw as? [[String:UInt64]], list.count <= 1024,
              list.allSatisfy({$0[src] != nil && $0[dst] != nil}) else {
            throw failure("KEY_MAPPING_FORMAT", "已有系统键位映射无法安全读取，未覆盖它。")
        }
        return list
    }
    static func writeVerified(_ rows: [[String:UInt64]], read: () throws -> [[String:UInt64]],
                              set: () -> Bool, settle: () -> Void) throws {
        // Restoring an already restored service must not require another write.
        if try read() == rows { return }
        let accepted = set()
        // HID service properties can lag behind SetProperty. Read again without
        // repeating the write or overwriting a subsequent change by another app.
        for attempt in 0..<6 {
            if attempt > 0 { settle() }
            if try read() == rows { return }
        }
        throw failure("KEY_MAPPING_DENIED", "系统未确认按键适配（写入应答：\(accepted)），请重试。")
    }
    private func write(_ service: IOHIDServiceClient, _ rows: [[String:UInt64]]) throws {
        try Self.writeVerified(rows, read: { try self.mappings(service) },
            set: { IOHIDServiceClientSetProperty(service,self.property,rows as CFArray) },
            settle: { pump(0.05) })
    }
    private func save(_ records: [[String:Any]]) throws {
        try FileManager.default.createDirectory(at:journal.deletingLastPathComponent(),withIntermediateDirectories:true)
        try JSONSerialization.data(withJSONObject:records).write(to:journal,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:journal.path)
    }
    func restore() throws -> [String:Any] {
        guard FileManager.default.fileExists(atPath:journal.path) else { return ["restored":true] }
        client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        let raw = try JSONSerialization.jsonObject(with:Data(contentsOf:journal))
        guard let records = raw as? [[String:Any]],records.count <= 16 else {
            throw failure("KEY_MAPPING_BACKUP", "按键适配备份无法读取，已保留原文件。")
        }
        let devices = services()
        var pending = [[String:Any]]()
        for record in records {
            guard let registry = record["registry"] as? String,
                  let before = record["before"] as? [[String:UInt64]],
                  let installed = record["installed"] as? [[String:UInt64]] else {
                throw failure("KEY_MAPPING_BACKUP", "按键适配备份格式无效。")
            }
            // Registry IDs identify this device session. Unplugged services and
            // their in-memory properties no longer exist; never restore to a replacement.
            guard let service = devices.first(where:{id($0)==registry}) else { continue }
            do {
                var current = try mappings(service)
                for row in installed {
                    guard let source = row[src], let target = row[dst] else { continue }
                    // Preserve changes made by another utility after our install.
                    guard current.contains(where:{$0[src]==source && $0[dst]==target}) else { continue }
                    current.removeAll(where:{$0[src]==source})
                    current += before.filter({$0[src]==source})
                }
                try write(service,current)
            } catch {
                // A removed service loses its temporary mapping with it. Never
                // apply a saved mapping to a newly enumerated device session.
                if sessionStillExists(registry) {
                    diagnostic("Key restore failed for service \(registry): \(error)")
                    pending.append(record)
                }
            }
        }
        if pending.isEmpty { try FileManager.default.removeItem(at:journal) }
        else { try save(pending);throw failure("KEY_MAPPING_RESTORE", "部分按键尚未恢复，备份已保留，请重试恢复。") }
        return ["restored":true]
    }
    func apply(_ command: [String:Any]) throws -> [String:Any] {
        guard let rows = command["mappings"] as? [[String:UInt64]],
              command["profile"] == nil || command["profile"] as? String == "keycaps",
              Self.validMappings(rows,bluetooth:command["transport"] as? String == "bluetooth",keycaps:command["profile"] as? String == "keycaps") else { throw failure("KEY_MAPPING_INVALID", "按键适配参数无效。") }
        _ = try restore()
        // Do not keep an event-service snapshot across disconnects/reconnects.
        // Resolve after restore so the retained client owns these service refs.
        client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        let devices = try targetServices(command)
        if rows.isEmpty { return ["applied":true,"verified":true,"services":0] }
        guard IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted else { throw failure("INPUT_MONITORING_REQUIRED", "请先允许输入监控，再继续适配。") }
        guard !devices.isEmpty else { throw failure("DEVICE_NOT_FOUND", "请连接要适配的键盘。") }
        var records = [[String:Any]]()
        do {
            for service in devices {
                let relevant = rows.filter { row in
                    Self.serviceAcceptsSource(row[src]!, conforms: { IOHIDServiceClientConformsTo(service,$0,$1) != 0 })
                }
                if relevant.isEmpty {continue}
                let before = try mappings(service)
                let sources = Set(relevant.compactMap{$0[src]})
                guard !before.contains(where:{ sources.contains($0[src] ?? 0) && !relevant.contains($0) }) else {
                    throw failure("KEY_MAPPING_CONFLICT", "这些媒体键已有自定义映射，未覆盖它；请先恢复原映射或在官方驱动中设置标准 F 键。")
                }
                let installed = relevant.filter { !before.contains($0) }
                if installed.isEmpty { continue }
                records.append(["registry":id(service),"before":before,"installed":installed])
                try save(records) // Durable before the first mutation.
                try write(service,before+installed)
            }
            for row in rows {
                guard try devices.contains(where:{ try mappings($0).contains(row) }) else {
                    throw failure("KEY_MAPPING_UNSUPPORTED", "此系统未接受媒体键转换，请使用官方驱动设置标准 F 键。")
                }
            }
            return ["applied":true,"verified":true,"services":records.count]
        } catch { _ = try restore(); throw error }
    }
    func status(_ command: [String:Any]) throws -> [String:Any] {
        guard let rows=command["mappings"] as? [[String:UInt64]],
              command["profile"] == nil || command["profile"] as? String == "keycaps",
              Self.validMappings(rows,bluetooth:command["transport"] as? String == "bluetooth",keycaps:command["profile"] as? String == "keycaps") else {
            throw failure("KEY_MAPPING_INVALID", "按键适配参数无效。")
        }
        client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        let devices=try targetServices(command)
        let verified = try !devices.isEmpty && rows.allSatisfy { row in
            try devices.contains { try mappings($0).contains(row) }
        }
        return ["verified":verified]
    }
}


struct BridgeError: Error, CustomStringConvertible {
    let code: String
    let message: String
    var controlDiagnostic: [String:Any]? = nil
    var rotaryDiagnostic: [String:Any]? = nil
    var description: String { "\(code): \(message)" }
    var json: [String: Any] {
        var value: [String:Any] = ["code":code,"message":message]
        if let controlDiagnostic=controlDiagnostic {value["controlDiagnostic"]=controlDiagnostic}
        if let rotaryDiagnostic=rotaryDiagnostic {value["rotaryDiagnostic"]=rotaryDiagnostic}
        return value
    }
}

func failure(_ code: String, _ message: String) -> BridgeError {
    BridgeError(code: code, message: message)
}
func diagnostic(_ message: String) {
    writePipe(STDERR_FILENO, Data((message + "\n").utf8))
}
func writePipe(_ descriptor:Int32, _ data:Data) {
    data.withUnsafeBytes { raw in
        var offset=0
        while offset<raw.count {
            let written=Darwin.write(descriptor,raw.baseAddress!.advanced(by:offset),raw.count-offset)
            if written>0 {offset+=written}
            else if written==0 || errno != EINTR {break}
        }
    }
}
func permissionSnapshot() -> [String: Any] {
    ["inputMonitoring": IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted,
     "accessibility": AXIsProcessTrusted(),
     "canPostEvents": IOHIDCheckAccess(kIOHIDRequestTypePostEvent) == kIOHIDAccessTypeGranted,
     "promptsRequested": false]
}
func permissionSettingsURL(_ value: Any?) throws -> URL {
    let pane: String
    switch value as? String {
    case "inputMonitoring": pane = "Privacy_ListenEvent"
    case "accessibility": pane = "Privacy_Accessibility"
    default: throw failure("INVALID_PERMISSION", "仅支持输入监控和辅助功能设置。")
    }
    return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!
}
func openPermissionSettings(_ permission: Any?) throws -> [String: Any] {
    let url = try permissionSettingsURL(permission)
    // The app uses its own permission bridge. The standalone/browser fallback
    // still needs to request trust before opening a page on a clean Mac.
    if permission as? String == "inputMonitoring", IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) != kIOHIDAccessTypeGranted {
        _ = CGRequestListenEventAccess()
    } else if permission as? String == "accessibility", !AXIsProcessTrusted() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true] as CFDictionary)
    }
    guard NSWorkspace.shared.open(url) else {
        throw failure("SETTINGS_OPEN_FAILED", "无法打开系统设置，请在“隐私与安全性”中打开对应权限页面。")
    }
    // A request does not grant access; report only a fresh preflight result.
    return ["opened": true, "permission": permission as! String, "permissions": permissionSnapshot()]
}
func emit(_ object: [String: Any]) {
    guard JSONSerialization.isValidJSONObject(object),
          let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return }
    var output = data; output.append(10)
    // A vanished parent must not throw an Objective-C broken-pipe exception
    // before the device's shutdown restoration has run.
    writePipe(STDOUT_FILENO, output)
}
func pump(_ seconds: TimeInterval) {
    let deadline = ProcessInfo.processInfo.systemUptime + seconds
    repeat {
        _ = CFRunLoopRunInMode(.defaultMode, min(0.005, max(0.0001, deadline - ProcessInfo.processInfo.systemUptime)), true)
    } while ProcessInfo.processInfo.systemUptime < deadline
}
func hexColors(_ bytes: [UInt8]) -> [String] {
    stride(from: 0, to: bytes.count - 2, by: 3).map {
        String(format: "#%02x%02x%02x", bytes[$0], bytes[$0 + 1], bytes[$0 + 2])
    }
}
func parseColor(_ value: String) throws -> [UInt8] {
    let s = value.hasPrefix("#") ? String(value.dropFirst()) : value
    guard s.count == 6, s.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "0123456789abcdefABCDEF").contains($0) }),
          let number = UInt32(s, radix: 16) else {
        throw failure("INVALID_COLOR", "Colors must be six hexadecimal digits, for example #ff4080.")
    }
    return [UInt8((number >> 16) & 255), UInt8((number >> 8) & 255), UInt8(number & 255)]
}
func parseColors(_ value: Any?, count: Int) throws -> [UInt8] {
    guard let colors = value as? [String], colors.count == count else {
        throw failure("INVALID_COLORS", "colors must contain exactly \(count) strings in #rrggbb form.")
    }
    return try colors.flatMap(parseColor)
}

// Device profiles keep the USB identity, protocol schema and restoration
// namespace together. A Kick is never treated as an Air with fewer LEDs.
enum USBKeyboardModel: String, CaseIterable {
    case air75ISO = "air75-v3-iso", air75JIS = "air75-v3-jis"
    case air75 = "air75-v3", kick75 = "kick75"
    case node75LP = "node75-lp"
    case node75HP = "node75-hp"
    case node100LP = "node100-lp"
    case node100HP = "node100-hp"
    case air65 = "air65-v3"
    case air100 = "air100-v3"

    static let productIDs = [0x1028, 0x102a, 0x1029, 0x1026, 0x1027, 0x1030, 0x1031, 0x102b, 0x102d, 0x1037, 0x1036]
    static func identify(vendor: Int, product: Int) -> USBKeyboardModel? {
        guard vendor == 0x19f5 else { return nil }
        switch product { case 0x1028: return .air75; case 0x1026,0x1027: return .kick75;
        case 0x102a: return .air75ISO
        case 0x1029: return .air75JIS
        case 0x1030: return .node75LP
        case 0x1031: return .node75HP
        case 0x102b: return .air65
        case 0x102d: return .air100
        case 0x1037: return .node100LP
        case 0x1036: return .node100HP
        default: return nil }
    }
    var name: String { switch self { case .air75: return "Air75 V3 ANSI"; case .kick75: return "Kick75 ANSI";
        case .air75ISO: return "Air75 V3 ISO"
        case .air75JIS: return "Air75 V3 JIS"
        case .node75LP: return "NODE75 LP ANSI"
        case .node75HP: return "NODE75 HP ANSI"
        case .air65: return "Air65 V3 ANSI"
        case .air100: return "Air100 V3 ANSI"
        case .node100LP: return "NODE100 LP ANSI"
        case .node100HP: return "NODE100 HP ANSI"
    } }
    var keyCount: Int { switch self { case .air75ISO: return 85; case .air75JIS: return 88; case .air75: return 84; case .kick75: return 80; case .node75LP: return 84; case .node75HP: return 82; case .air65: return 68; case .air100: return 99; case .node100LP: return 103; case .node100HP: return 109 } }
    var sideCount: Int { switch self { case .air75, .air75ISO, .air75JIS: return 20; case .kick75: return 5; case .node75LP: return 5; case .node75HP: return 5; case .air65: return 20; case .air100: return 20; case .node100LP: return 5; case .node100HP: return 5 } }
    var rows: UInt8 { switch self { case .air75, .air75ISO, .air75JIS: return 6; case .kick75: return 6; case .node75LP: return 6; case .node75HP: return 6; case .air65: return 5; case .air100: return 6; case .node100LP: return 6; case .node100HP: return 6 } }
    var columns: UInt8 { switch self { case .air75, .air75ISO, .air75JIS: return 16; case .kick75: return 15; case .node75LP: return 16; case .node75HP: return 16; case .air65: return 15; case .air100: return 18; case .node100LP: return 19; case .node100HP: return 19 } }
    var extraKeys: Int { switch self { case .air75, .air75ISO, .air75JIS: return 2; case .kick75: return 2; case .node75LP: return 5; case .node75HP: return 5; case .air65: return 2; case .air100: return 2; case .node100LP: return 5; case .node100HP: return 5 } }
    // D2 returns matrix-scan order; D8 addresses the physical palette.
    // Exact tables come from each qualified firmware's initialized matrix map.
    var rgbWriteIndices:[Int] { switch self {
        case .node75LP: return [0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,30,29,28,27,26,25,24,23,22,21,20,19,18,17,16,31,32,33,34,35,36,37,38,39,40,41,42,43,44,45,59,58,57,56,55,54,53,52,51,50,49,48,47,46,60,61,62,63,64,65,66,67,68,69,70,71,72,73,83,82,81,80,79,78,77,76,75,74]
        case .node75HP: return [0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,29,28,27,26,25,24,23,22,21,20,19,18,17,16,15,30,31,32,33,34,35,36,37,38,39,40,41,42,43,44,58,57,56,55,54,53,52,51,50,49,48,47,46,45,59,60,61,62,63,64,65,66,67,68,69,70,71,72,81,80,79,78,77,76,75,74,73]
        case .node100LP: return [0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,37,36,35,34,33,32,31,30,29,28,27,26,25,24,23,22,21,20,19,38,39,40,41,42,43,44,45,46,47,48,49,50,51,52,53,54,55,56,73,72,71,70,69,68,67,66,65,64,63,62,61,60,59,58,57,74,75,76,77,78,79,80,81,82,83,84,85,86,87,88,89,90,91,102,101,100,99,98,97,96,95,94,93,92]
        case .node100HP: return [0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,41,40,39,38,37,36,35,34,33,32,31,30,29,28,27,26,25,24,23,42,43,44,45,46,47,48,49,50,51,52,53,54,55,56,57,58,59,60,78,77,76,75,74,73,72,71,70,69,68,67,63,66,19,61,20,65,64,79,80,81,82,83,84,85,86,87,88,89,90,94,62,22,91,21,92,93,108,107,106,105,104,103,102,101,95,100,99,98,97,96]
        default: return Array(0..<keyCount)
    } }
    var canvasCount: Int { max(84,keyCount) }
    var totalCount: Int { keyCount + sideCount }
    var matrixKeyCount: Int { Int(rows) * Int(columns) }
    var keymapKeyCount: Int { matrixKeyCount + extraKeys }
    // The ISO firmware exposes the side buffer, but does not implement side control.
    var supportsSideControl: Bool { self != .air75ISO }
    var isAir75Family: Bool { self == .air75 || self == .air75ISO || self == .air75JIS }
    var globalPalette: Bool { !isAir75Family }
    func usesAirLinkPalette(_ firmware: [UInt8]) -> Bool {
        guard S4.hasS4Header(firmware) else { return false }
        // D5 now returns 22 bytes on these two releases. D8 is profile-aware
        // and D2 reports scaled channels. Do not infer this from a major alone.
        switch self {
        case .kick75: return firmware.prefix(6).elementsEqual([3,0,5,170,8,0])
        case .node75LP: return firmware.prefix(6).elementsEqual([3,0,2,170,8,0])
        default: return isAir75Family && S4.isAirLinkLighting(firmware)
        }
    }
    var protocolName: String { self == .air75 ? "air75-s4" : rawValue + "-s4" }
    var sideModeLimit: UInt8 { sideCount == 5 ? 3 : 4 }
    var qualifiedFirmware: String { switch self { case .air75: return "1.0.23.6"; case .kick75: return "4.0.18.6";
        case .air75ISO: return "2.0.2.8"
        case .air75JIS: return "2.0.0.7"
        case .node75LP: return "1.0.10.6"
        case .node75HP: return "1.0.10.6"
        case .air65: return "1.0.5.6"
        case .air100: return "1.0.6.6"
        case .node100LP: return "1.0.7.6"
        case .node100HP: return "1.0.7.6"
    } }
    var minimumFirmware: String { self == .air75 ? "1.0.16.6" : isAir75Family ? "2.0.0.7" : qualifiedFirmware }
    func hasQualifiedFirmware(_ firmware:[UInt8]) -> Bool {
        guard firmware.count == 8,firmware[3] == 0xaa,firmware[5] == 0 else { return false }
        // Automatic wake and sleep leases have a separate qualification gate.
        // A compatible RGB probe is not evidence for F3/F5.
        return S4.firmwareVersion(firmware) == qualifiedFirmware || (isAir75Family && S4.isAirLinkFirmware(firmware))
    }
    func supportsFunctionKeyAdaptation(_ firmware:[UInt8]) -> Bool {
        self != .air65 && S4.supportsPerKey(firmware,model:self)
    }
    func supportsWakeAnimation(_ firmware:[UInt8]) -> Bool {
        // Automatic RGB at connection is opt-in per tested build. It does
        // not confer permission to change sleep settings or recover old F4.
        hasQualifiedFirmware(firmware) ||
            (self == .air75 && S4.isAirLinkLighting(firmware) && S4.firmwareVersion(firmware) == "2.0.2.8")
    }
    func supportsBoardSleep(_ firmware:[UInt8]) -> Bool {
        // F3/F5 have been checked independently for these exact firmwares.
        // Do not infer sleep writes from RGB or connection-wake support.
        (self == .air75 || self == .kick75) && hasQualifiedFirmware(firmware)
    }
    func validGeometry(_ value: [UInt8]) -> Bool {
        value.count == 8 && value[0] <= 1 && Array(value[1...4]) == [8,4,rows,columns] &&
            (value[5] & 0x80 != 0 ? Int(value[5] & 0x7f) == extraKeys : extraKeys == 2)
    }
}

enum S4 {
    static let reportSize = 64
    // Air75 V3 D1 returns one byte. The following zero is unencrypted padding,
    // not a high byte: decoding it with key 0x80 turned 104 into 32872.
    static let ledCountLength = 1
    static let allowedCommands: Set<UInt8> = [0xa0, 0xa1, 0xb1, 0xb2, 0xb3, 0xd1, 0xd2, 0xd5, 0xd6, 0xd8, 0xf3, 0xf5]
    // NuPhyIO's Air75 V3 capability table: per-key mode starts at 1.0.16.6;
    // preset shapes extend D5/D6 from 17 to 22 bytes at 1.0.17.6. Keep minor
    // releases open, but require the same protocol family and read-only probes.
    // Only the reviewed upgrade may claim a historical F4 recovery record.
    static func isAirLinkFirmware(_ firmware:[UInt8]) -> Bool {
        firmware.count == 8 && Array(firmware.prefix(6)) == [0,0,2,170,7,0]
    }
    static func hasS4Header(_ firmware:[UInt8]) -> Bool {
        firmware.count == 8 && firmware[3] == 0xaa && firmware[5] == 0
    }
    // A1 supplies [patch, minor, major, signature, revision, high, ...].
    // This selects a candidate USB packet layout, never write permission.
    // connect() still requires A0 geometry, D1 count, D5 fields, all D2
    // segments and an unchanged A1 identity/session before granting control.
    static func isAirLinkLighting(_ firmware:[UInt8]) -> Bool {
        hasS4Header(firmware) && AirLinkLightingFamily.matches(major: firmware[2], revision: firmware[4])
    }
    static func hasAirPresetAliases(_ firmware:[UInt8], model: USBKeyboardModel) -> Bool {
        (model == .air75 && Array(firmware.prefix(6)) == [23,0,1,170,6,0]) || model.usesAirLinkPalette(firmware)
    }
    static func stateLength(_ firmware: [UInt8], model: USBKeyboardModel = .air75) -> Int? {
        guard hasS4Header(firmware) else { return nil }
        if model.usesAirLinkPalette(firmware) {return 22}
        guard firmware[4] == 6 else { return nil }
        if model == .kick75 {
            return firmware[2] == 4 && (firmware[1] > 0 || firmware[0] >= 15) ? 17 : nil
        }
        guard firmware[2] == 1 else { return nil }
        let minimumPatch: UInt8
        switch model {
        case .air75: return firmware[1] > 0 || firmware[0] >= 17 ? 22 : 17
        case .node75LP, .node75HP: minimumPatch = 10
        case .air65: minimumPatch = 5
        case .air100: minimumPatch = 6
        case .node100LP, .node100HP: minimumPatch = 7
        default: return nil
        }
        return firmware[1] > 0 || firmware[0] >= minimumPatch ? 17 : nil
    }
    static func supportsPerKey(_ firmware: [UInt8], model: USBKeyboardModel = .air75) -> Bool {
        guard stateLength(firmware, model: model) != nil else { return false }
        // D5 and D2 are readable even before D8 was introduced.
        if model == .kick75 { return model.usesAirLinkPalette(firmware) || firmware[1] > 0 || firmware[0] >= 18 }
        if model == .air75 { return isAirLinkLighting(firmware) || firmware[1] > 0 || firmware[0] >= 16 }
        return true
    }
    static func renderedChannel(_ byte: UInt8, value: Int, index: Int, model: USBKeyboardModel) -> UInt8 {
        let scaled = Int(byte) * value / 255
        // Only Air75 has the extra G/B attenuation on its last (module) LED.
        return UInt8(model.isAir75Family && index > (model.keyCount - 1) * 3 ? scaled * 150 / 255 : scaled)
    }
    static func renderedCustomByte(_ value: UInt8, index: Int, firmware: [UInt8], model: USBKeyboardModel = .air75) -> UInt8 {
        guard stateLength(firmware, model: model) == 22 else { return value }
        return renderedChannel(value, value: 200, index: index, model: model)
    }
    static func renderedCustomColors(_ colors: [UInt8], firmware: [UInt8], model: USBKeyboardModel = .air75) -> [UInt8] {
        colors.enumerated().map { renderedCustomByte($0.element, index: $0.offset, firmware: firmware, model: model) }
    }
    static func paletteFromRendered(_ colors: [UInt8], firmware: [UInt8], high: Bool = false, model: USBKeyboardModel = .air75) throws -> [UInt8] {
        try colors.enumerated().map { index, value in
            let candidates = (0...255).filter { renderedCustomByte(UInt8($0), index: index, firmware: firmware, model: model) == value }
            guard let input = high ? candidates.last : candidates.first else {
                throw failure("CUSTOM_BACKUP_LOSSY", "Cannot reconstruct the keyboard's custom palette; original state retained.")
            }
            return UInt8(input)
        }
    }
    // D2 exposes rendered bytes, including at full brightness. Use both readbacks
    // to disambiguate raw palette entries that round to the same full-bright byte.
    static func airLinkPalette(full: [UInt8], original: [UInt8], state: [UInt8], firmware: [UInt8], brightnessLast: Bool, model: USBKeyboardModel = .air75) throws -> [UInt8] {
        guard full.count == model.keyCount * 3, original.count == full.count, state.count == 22 else {
            throw failure("INVALID_BACKUP", "Invalid AIRLINK original or full-bright palette.")
        }
        let low = try paletteFromRendered(full, firmware: firmware, model: model)
        guard full != original else { return low }
        let high = try paletteFromRendered(full, firmware: firmware, high: true, model: model)
        let rgbValue = Int(state[6..<9].max()!) * 200 / 255
        let likely = brightnessLast ? [Int(state[1]) * 2, rgbValue] : [rgbValue, Int(state[1]) * 2]
        for value in likely + Array(0...200) {
            var raw = [UInt8]()
            for i in full.indices {
                guard let candidate = (low[i]...high[i]).first(where: {
                    renderedChannel($0, value: value, index: i, model: model) == original[i]
                }) else { break }
                raw.append(candidate)
            }
            if raw.count == full.count { return raw }
        }
        throw failure("CUSTOM_BACKUP_LOSSY", "未能核对原灯效的全部键灯。请重试，原始配色已保留。")
    }
    static func validGeometry(_ value: [UInt8]) -> Bool {
        value.count == 8 && value[0] <= 1 && Array(value[1...4]) == [8,4,6,16] &&
            (value[5] & 0x80 == 0 || value[5] & 0x7f == 2)
    }
    static func validState(_ state: [UInt8], firmware: [UInt8], model: USBKeyboardModel = .air75) -> Bool {
        guard let length = stateLength(firmware, model: model), state.count == length else { return false }
        let maxMode: UInt8 = length == 22 ? 22 : (supportsPerKey(firmware,model:model) ? 21 : 20)
        return state[0] <= maxMode && state[1] <= 100 && state[2] <= 4 &&
            state[3] <= 3 && state[4] <= 1 && state[9] <= model.sideModeLimit && state[10] <= 100 &&
            state[11] <= 4 && state[12] <= 1 && (length == 17 || (state[17] <= 7 && state[21] <= 4))
    }
    static func readableState(_ state: [UInt8], firmware: [UInt8], model: USBKeyboardModel = .air75) -> Bool {
        guard stateLength(firmware, model: model) == 22, state.count == 22 else { return validState(state, firmware: firmware, model: model) }
        // NuPhyIO clamps the *read* shape-speed byte; some 1.0.23.6 boards
        // return e.g. 94 here. That is not a different packet schema. Retain
        // the raw byte in the journal, but never send it through the setter.
        var checked = state
        checked[21] = 0
        return validState(checked, firmware: firmware, model: model)
    }
    struct StateWriteSegment {
        let address: Int
        let payload: [UInt8]
    }
    static func stateWritePlan(_ target: [UInt8], current: [UInt8], firmware: [UInt8], model: USBKeyboardModel = .air75) throws -> [StateWriteSegment] {
        guard readableState(target, firmware: firmware, model: model), readableState(current, firmware: firmware, model: model) else {
            throw failure("INVALID_STATE", "Refusing an invalid lighting configuration.")
        }
        // NuPhyLab owns main/side fields 0...16. Preset fields 17...21
        // are never changed by this software, so never replay them from a
        // stale journal, even when they are valid setter values. Firmware or
        // another configurator may change these fields while USB is absent.
        var payload = Array(target.prefix(model.supportsSideControl ? 17 : 9))
        // 1.0.23.6 also mirrors the keyboard-owned preset shape at byte 5.
        // Retain its live value when committing the complete main/side prefix.
        if hasAirPresetAliases(firmware, model:model) { payload[5] = current[5] }
        return [StateWriteSegment(address: 0, payload: payload)]
    }
    // 1.0.23.6 stores the main colour as byte HSV, with V scaled to 200.
    // D5 converts it back to RGB (official functions 0x4d92 / 0x4f16).
    // Feeding that RGB straight back into D6 can change the hue, e.g.
    // [64,0,14] -> [64,0,17]. Find an input whose readback is EXACTLY the
    // saved colour instead of weakening restore verification or accumulating drift.
    static func mainColorReadback(_ rgb: [UInt8]) -> [UInt8] {
        let r = Int(rgb[0]), g = Int(rgb[1]), b = Int(rgb[2])
        let hi = max(r,g,b), lo = min(r,g,b), delta = hi-lo
        let value = ((hi * 200 / 255) * 255 + 100) / 200
        if delta == 0 { return Array(repeating: UInt8(value), count: 3) }
        let saturation = Int(Float(delta) / Float(hi) * 255 + 0.5)
        var hue: Float
        if hi == r { hue = Float(g-b) / Float(delta) * 43 }
        else if hi == g { hue = (Float(b-r) / Float(delta) + 2) * 43 }
        else { hue = (Float(r-g) / Float(delta) + 4) * 43 }
        if hue < 0 { hue += 255 }
        let h = Int(hue + 0.5) & 255, region = h / 43, remainder = (h - region * 43) * 6
        let p = ((255-saturation) * value + 127) / 255
        let q = ((255-saturation * remainder / 255) * value + 127) / 255
        let t = ((255-saturation * (255-remainder) / 255) * value + 127) / 255
        let result: [Int]
        switch region {
        case 0: result = [value,t,p]
        case 1: result = [q,value,p]
        case 2: result = [p,value,t]
        case 3: result = [p,q,value]
        case 4: result = [t,p,value]
        default: result = [value,p,q]
        }
        return result.map(UInt8.init)
    }
    static func stableAirLinkMainColor(_ state:[UInt8],firmware:[UInt8],model:USBKeyboardModel) -> Bool {
        guard model.usesAirLinkPalette(firmware),state.count == 22 else {return true}
        let color=Array(state[6..<9])
        return mainColorReadback(color)==color
    }
    static func requireRestorableMainColor(_ state:[UInt8],firmware:[UInt8],model:USBKeyboardModel,original:Bool=false) throws {
        if original && model.usesAirLinkPalette(firmware) && state.first == 21 {
            throw failure("AIRLINK_ORIGINAL_MODE_UNVERIFIED", "这份旧恢复记录缺少自定义背光的亮度校验，已保留原记录。")
        }
        guard stableAirLinkMainColor(state,firmware:firmware,model:model) else {
            throw failure("AIRLINK_COLOR_RESTORE_UNVERIFIED", "原主灯颜色无法精确还原，已暂停背光写入。")
        }
    }
    static func exactMainColorInput(_ target: [UInt8]) throws -> [UInt8] {
        if mainColorReadback(target) == target { return target }
        // Bound the search to one hue quantization interval plus value rounding.
        // A colour outside the proven model fails closed, keeping its journal.
        for radius in [4,8,16] {
            for r in max(0,Int(target[0])-radius)...min(255,Int(target[0])+radius) {
                for g in max(0,Int(target[1])-radius)...min(255,Int(target[1])+radius) {
                    for b in max(0,Int(target[2])-radius)...min(255,Int(target[2])+radius) {
                        let input = [UInt8(r),UInt8(g),UInt8(b)]
                        if mainColorReadback(input) == target { return input }
                    }
                }
            }
        }
        throw failure("RESTORE_COLOR_UNREPRESENTABLE", "Cannot exactly encode saved main colour \(target); original backup retained.")
    }
    static func statesMatch(_ expected: [UInt8], _ observed: [UInt8], firmware: [UInt8], model: USBKeyboardModel = .air75) -> Bool {
        guard let length = stateLength(firmware, model: model), expected.count == length, observed.count == length else { return false }
        // Official Air75 V3 1.0.16.6: both D6 dispatch tables skip offsets
        // 5 and 13; D5 leaves these palette-index slots unpopulated. They are
        // not restorable configuration. Every other byte remains strict.
        // The six additional qualified S4 firmwares allocate 17 bytes for D5
        // but never fill offsets 5/13; both D6 tables skip those entries.
        // They are heap residue, not configuration. Other bytes stay exact.
        let qualifiedAdditional = !model.isAir75Family && model != .kick75 && length == 17
        let unusedPaletteSlots = (model == .air75 && Array(firmware.prefix(6)) == [0x10, 0, 1, 0xaa, 6, 0]) || qualifiedAdditional
        // 1.0.23.6 D5 now mirrors shape at offset 5, but still never populates
        // offset 13. Its D6 dispatch table skips 13 (official binary 0x44424).
        let unusedSidePalette = hasAirPresetAliases(firmware, model:model)
        return expected.indices.allSatisfy {
            (unusedPaletteSlots && ($0 == 5 || $0 == 13)) || (unusedSidePalette && $0 == 13) || expected[$0] == observed[$0]
        }
    }
    static func ownedStateMatches(_ expected: [UInt8], _ observed: [UInt8], firmware: [UInt8], model: USBKeyboardModel = .air75) -> Bool {
        guard let length = stateLength(firmware, model: model), expected.count == length, observed.count == length else { return false }
        var ownedTarget = expected
        // The full comparator stays available for exact snapshot comparisons;
        // writes/restoration verify the fields this application actually owns.
        if !model.supportsSideControl { ownedTarget.replaceSubrange(9..<17, with: observed[9..<17]) }
        if length == 22 { ownedTarget.replaceSubrange(17..<22, with: observed[17..<22]) }
        if hasAirPresetAliases(firmware, model:model) { ownedTarget[5] = observed[5] }
        return statesMatch(ownedTarget, observed, firmware: firmware, model: model)
    }
    static func presetFieldsDiffer(_ saved: [UInt8], _ current: [UInt8], firmware: [UInt8], model: USBKeyboardModel = .air75) -> Bool {
        guard stateLength(firmware, model: model) == 22, saved.count == 22, current.count == 22 else { return false }
        return saved.suffix(5) != current.suffix(5) ||
            (hasAirPresetAliases(firmware, model:model) && saved[5] != current[5])
    }
    static func checksum(_ bytes: [UInt8]) -> UInt8 {
        bytes.dropFirst(4).reduce(UInt8(0)) { $0 &+ $1 }
    }
    static func stateMismatchCode(expected: [UInt8], observed: [UInt8]) -> String {
        // A disabled board master switch ACKs D6 but skips its setter. Only
        // classify after delayed readback fails, never from zero brightness alone.
        let wantsLight = [17,22].contains(expected.count) && (expected[0] != 0 || expected[1] > 0 || expected[10] > 0)
        let staysOff = observed.count == expected.count && [17,22].contains(observed.count) && observed[0] == 0 && observed[1] == 0 && observed[10] == 0
        return wantsLight && staysOff ? "LIGHTING_DISABLED" : "STATE_VERIFY_FAILED"
    }
    static func restoreTarget(_ state: [UInt8]) -> [UInt8] {
        // D5 can expose mode 0 while the board's master switch is off, but D6
        // does not store mode 0. Restore its visible off state using stock
        // static mode at zero brightness; all remaining fields are preserved.
        guard [17,22].contains(state.count), state[0] == 0, state[1] == 0, state[10] == 0 else { return state }
        var target = state
        target[0] = 2
        return target
    }
    static func frame(command: UInt8, length: Int, address: Int = 0, payload: [UInt8] = [], handle: UInt8 = 0, key: UInt8) throws -> [UInt8] {
        guard allowedCommands.contains(command), (0...56).contains(length), payload.count <= 56,
              (0...65535).contains(address), payload.isEmpty || payload.count == length,
              handle == 0 || (handle == 1 && [0xd5,0xd6,0xd8].contains(command)) else {
            throw failure("INVALID_FRAME", "Command, length, or address is outside the bridge's allowlist.")
        }
        if command == 0xb3 {
            // One aligned function-key slot in the Mac base matrix. The caller
            // additionally requires its exact model, factory map and durable lease.
            let value=payload.count==2 ? Int(payload[0])<<8 | Int(payload[1]) : -1
            guard length == 2, address >= 0, address < 228, address % 2 == 0,
                  handle == 0, (58...69).contains(value) || [105,106,32262,32263,32264,32278,172,174,171,168,170,169].contains(value) else {
                throw failure("INVALID_FRAME", "Only journaled factory function-key leases are permitted.")
            }
        }
        // Inspected AIR 1.0.23.6 and Kick 4.0.18.6: F3 is a board-global four-byte read;
        // F5 address 0 / length 1 changes only enable. Never expose the
        // official client's wider sleep-time setters or profile handles.
        if command == 0xf3 {
            guard length == 4, address == 0, payload.isEmpty, handle == 0 else {
                throw failure("INVALID_FRAME", "Only the four-byte board sleep read is permitted.")
            }
        }
        if command == 0xf5 {
            guard length == 1, address == 0, handle == 0, payload == [0] || payload == [1] else {
                throw failure("INVALID_FRAME", "Only the journaled board sleep enable flag may be written.")
            }
        }
        var bytes = [UInt8](repeating: 0, count: reportSize)
        bytes[0] = 0x55; bytes[1] = command
        bytes[4] = UInt8(length) ^ key
        bytes[5] = UInt8(address & 255) ^ key
        bytes[6] = UInt8(address >> 8) ^ key
        bytes[7] = handle ^ key // D5/D6 use the board's active Mac (0) / Win (1) profile.
        for (i, value) in payload.enumerated() { bytes[8 + i] = value ^ key }
        bytes[3] = checksum(bytes)
        return bytes
    }
    static func validate(_ raw: [UInt8], command: UInt8) throws {
        guard raw.count == reportSize, raw[0] == 0xaa, raw[1] == command, raw[2] == 0 else {
            throw failure("INVALID_REPLY", "HID response marker, command or report length did not match.")
        }
        guard raw[3] == checksum(raw) else { throw failure("INVALID_CHECKSUM", "HID response checksum did not match.") }
    }
    // Only reads may be retried. A failed write can already have reached the
    // keyboard; replaying it would silently overwrite a later user change.
    static func retryableProbe(_ error: Error) -> Bool {
        guard let error = error as? BridgeError else { return false }
        return ["HID_TIMEOUT", "HID_WRITE_FAILED", "INVALID_REPLY", "INVALID_CHECKSUM",
                "ROUTE_MISMATCH", "WRONG_LED_COUNT", "FIRMWARE_REPLY", "SESSION_CHANGED",
                "UNSUPPORTED_PROTOCOL"].contains(error.code)
    }
    static func decode(_ raw: [UInt8], command: UInt8, length: Int, address: Int = 0, handle: UInt8 = 0, key: UInt8) throws -> [UInt8] {
        try validate(raw, command: command)
        let route = [UInt8(length), UInt8(address & 255), UInt8(address >> 8), handle]
        let rawRoute = Array(raw[4..<8])
        guard rawRoute == route || rawRoute.map({ $0 ^ key }) == route else {
            throw failure("ROUTE_MISMATCH", "HID response route did not match; another configurator may own the session.")
        }
        return raw[8..<(8 + length)].map { $0 ^ key }
    }
    static func identify(_ raw: [UInt8]) throws -> (UInt8, [UInt8]) {
        try validate(raw, command: 0xa1)
        // The firmware-info marker is a constant AA in payload byte 3.
        // Accept either documented plaintext or XORed routing, without EE.
        let key = raw[11] ^ 0xaa
        let info = try decode(raw, command: 0xa1, length: 8, key: key)
        guard info[3] == 0xaa else { throw failure("FIRMWARE_REPLY", "Unrecognized firmware identification response.") }
        return (key, info)
    }
    static func firmwareVersion(_ info: [UInt8]) -> String {
        guard info.count == 8, info[3] == 0xaa else { return "unknown" }
        // NuPhyIO S4 parseFirmwareVersion: bytes 2.1.0, then little-endian 4–5.
        return "\(info[2]).\(info[1]).\(info[0]).\(Int(info[4]) | Int(info[5]) << 8)"
    }
    static func decodeLEDCount(_ raw: [UInt8], key: UInt8, expected: Int = 104) throws -> Int {
        let payload = try decode(raw, command: 0xd1, length: ledCountLength, key: key)
        let count = Int(payload[0])
        guard count == expected else {
            throw failure("WRONG_LED_COUNT", "灯位数量校验失败：应为 \(expected)，实际为 \(count)。已停止灯效写入。")
        }
        return count
    }
}

struct LightingBackup: Codable, Equatable {
    var schema = 1
    var createdAt: String
    var vendorID = 0x19f5
    var productID = 0x1028
    var serial: String
    var firmware: [UInt8]
    var state: [UInt8]
    var renderedColors: [UInt8]
    // New firmware persists D8's custom palette after an idle debounce. Keep
    // that palette even when the user was displaying a different stock effect.
    var customColors: [UInt8]? = nil
    // Old releases always addressed Mac profile 0, even when Win was active.
    var lightingProfile: UInt8? = nil
    // Legacy journals own both zones. New side-only leases never restore main
    // settings or palettes, including rollback, reconnect and shutdown.
    var sideOnly: Bool? = nil
    // Older combined leases include the side zone even on boards now limited to key lights.
    var mainOnly: Bool? = nil
    // Schema 3 records whether restoring the AIRLINK original requires a final
    // brightness-only D6. Nil means the physical palette has never been written.
    var brightnessLast: Bool? = nil
}

// Mac and Win have separate lighting configurations. Retain the inactive
// profile's journal until that profile is selected; never write it to the other.
struct LightingJournals {
    let legacyURL: URL
    var model: USBKeyboardModel = .air75
    var productID: Int = 0x1028
    func url(_ profile: UInt8) -> URL {
        legacyURL.deletingPathExtension().appendingPathExtension("profile-\(profile).json")
    }
    var profiles: [UInt8] { [UInt8(0), 1].filter { FileManager.default.fileExists(atPath: url($0).path) } }
    var hasLegacy: Bool { FileManager.default.fileExists(atPath: legacyURL.path) }
    func decode(_ data: Data) throws -> LightingBackup {
        let record = try JSONDecoder().decode(LightingBackup.self, from: data)
        let airLink = record.schema == 3 && model.usesAirLinkPalette(record.firmware) &&
            record.sideOnly != true && (record.customColors == nil) == (record.brightnessLast == nil)
        let legacy = record.brightnessLast == nil && ((record.schema == 1 && record.sideOnly != true) ||
            (record.schema == 2 && record.sideOnly == true && record.customColors == nil))
        guard (airLink || legacy), record.vendorID == 0x19f5, record.productID == productID,
              S4.readableState(record.state, firmware: record.firmware, model: model), record.renderedColors.count == model.totalCount * 3,
              record.customColors == nil || record.customColors?.count == model.keyCount * 3,
              (record.lightingProfile ?? 0) <= 1 else {
            throw failure("INVALID_BACKUP", "The lighting backup has an invalid schema or size.")
        }
        return record
    }
    func read(_ url: URL, serial: String) throws -> LightingBackup {
        do {
            let record = try decode(Data(contentsOf: url))
            if record.serial != serial && (model == .air75 || (!record.serial.isEmpty && !serial.isEmpty)) {
                throw failure("BACKUP_DEVICE_MISMATCH", "The pending backup belongs to a different keyboard serial number.")
            }
            return record
        } catch let error as BridgeError { throw error }
        catch { throw failure("BACKUP_READ_FAILED", "Cannot read the existing lighting backup: \(error.localizedDescription)") }
    }
    func migrateLegacy(serial: String) throws {
        guard hasLegacy else { return }
        let record = try read(legacyURL, serial: serial)
        let destination = url(record.lightingProfile ?? 0)
        // moveItem refuses to overwrite an existing journal. On a conflict,
        // retain both originals instead of choosing one and losing recovery.
        do { try FileManager.default.moveItem(at: legacyURL, to: destination) }
        catch { throw failure("BACKUP_MIGRATION_FAILED", "无法整理灯光恢复记录，原始备份已保留。") }
    }
    func archiveBeforeFirmwareChange(_ record: LightingBackup, serial: String) throws -> URL {
        let source = url(record.lightingProfile ?? 0)
        // Validate the durable original again; never discard or overwrite it.
        let durable = try read(source, serial: serial)
        guard durable.firmware == record.firmware else {
            throw failure("INVALID_BACKUP", "The recovery record changed during firmware migration.")
        }
        let directory = source.deletingLastPathComponent().appendingPathComponent("firmware-recovery-history")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let destination = directory.appendingPathComponent("\(source.deletingPathExtension().lastPathComponent)-\(S4.firmwareVersion(record.firmware))-\(UUID().uuidString).json")
        try FileManager.default.moveItem(at: source, to: destination)
        return destination
    }
    func preservePresetHistory(_ record: LightingBackup, serial: String) throws -> URL {
        let source = url(record.lightingProfile ?? 0)
        let durable = try read(source, serial: serial)
        guard durable == record else {
            throw failure("INVALID_BACKUP", "The original recovery record changed before archival.")
        }
        let bytes = try Data(contentsOf: source)
        guard try JSONDecoder().decode(LightingBackup.self, from: bytes) == record else {
            throw failure("INVALID_BACKUP", "The original recovery record changed during archival.")
        }
        let directory = source.deletingLastPathComponent().appendingPathComponent("preset-recovery-history")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // A failed retry must not produce unlimited identical history copies.
        for existing in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            where existing.pathExtension == "json" && existing.lastPathComponent.hasPrefix(source.deletingPathExtension().lastPathComponent + "-") {
            if (try? Data(contentsOf: existing)) == bytes { return existing.resolvingSymlinksInPath() }
        }
        let destination = directory.appendingPathComponent("\(source.deletingPathExtension().lastPathComponent)-\(UUID().uuidString).json")
        try bytes.write(to: destination, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
        let handle = try FileHandle(forWritingTo: destination)
        do { try handle.synchronize(); try handle.close() } catch { try? handle.close(); throw error }
        guard try Data(contentsOf: destination) == bytes else {
            throw failure("BACKUP_SAVE_FAILED", "The original recovery archive did not verify; active backup retained.")
        }
        return destination.resolvingSymlinksInPath()
    }
    func saveCustomColors(_ colors: [UInt8], record: LightingBackup, serial: String, brightnessLast: Bool? = nil) throws -> LightingBackup {
        guard colors.count == model.keyCount * 3 else { throw failure("INVALID_BACKUP", "Invalid custom palette size.") }
        let source = url(record.lightingProfile ?? 0)
        let original = try read(source, serial: serial)
        guard original == record, original.customColors == nil, (record.schema == 3) == (brightnessLast != nil) else { throw failure("INVALID_BACKUP", "The recovery record changed before palette capture.") }
        var updated = original; updated.customColors = colors; updated.brightnessLast = brightnessLast
        let temporary = source.appendingPathExtension(UUID().uuidString + ".tmp")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(updated).write(to: temporary, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
        let handle = try FileHandle(forWritingTo: temporary)
        do { try handle.synchronize(); try handle.close() } catch { try? handle.close(); throw error }
        guard Darwin.rename(temporary.path, source.path) == 0 else { throw failure("BACKUP_SAVE_FAILED", "Cannot preserve the original custom palette; no RGB frame was sent.") }
        return updated
    }
}

struct FunctionKeyAssignment: Codable, Equatable {
    let position: Int
    let target: Int
}
struct FunctionKeyBackup: Codable, Equatable {
    let firmware: [UInt8]
    let serial: String
    let locationId: Int
    let position: Int
    let original: [Int]
    // Optional fields preserve decoding of legacy AIR-only schema-1 leases.
    // A metadata-free record is always AIR; it can never restore to Kick.
    var modelId: String? = nil
    var productID: Int? = nil
    var keymapKeyCount: Int? = nil
    // Schema extension for qualified NODE/AIR models with shared media inputs.
    // Original records without this field remain the single F4 lease.
    var leased: [FunctionKeyAssignment]? = nil
    var assignments: [FunctionKeyAssignment] { leased ?? [FunctionKeyAssignment(position:position,target:61)] }
}

// Sleep enable is board-global, unlike the two independent RGB profiles.
// Keep its original separately so profile changes cannot replace its baseline.
struct BoardSleepBackup: Codable, Equatable {
    var schema = 1
    var createdAt: String
    var vendorID = 0x19f5
    var productID = 0x1028
    var serial: String
    var firmware: [UInt8]
    var original: [UInt8]
    var installedEnable: UInt8 = 0
}

struct BoardSleepJournal {
    let url: URL
    var exists: Bool { FileManager.default.fileExists(atPath: url.path) }
    // A retained journal can be validated while no keyboard is attached. Device
    // matching is a separate prerequisite for every actual read/write lease.
    func readRetained() throws -> BoardSleepBackup {
        do { return try Self.decodeRetained(Data(contentsOf: url)) }
        catch let error as BridgeError { throw error }
        catch { throw failure("SLEEP_BACKUP_INVALID", "The original board sleep record cannot be read; it has been retained.") }
    }
    static func decodeRetained(_ data: Data) throws -> BoardSleepBackup {
        let saved: BoardSleepBackup
        do { saved = try JSONDecoder().decode(BoardSleepBackup.self, from: data) }
        catch { throw failure("SLEEP_BACKUP_INVALID", "The original board sleep record cannot be read; it has been retained.") }
        guard saved.schema == 1, !saved.createdAt.isEmpty,
              let savedModel = USBKeyboardModel.identify(vendor:saved.vendorID,product:saved.productID),
              savedModel.supportsBoardSleep(saved.firmware),
              saved.original.count == 4, saved.original[0] <= 1, saved.installedEnable == 0,
              !saved.serial.isEmpty else {
            throw failure("SLEEP_BACKUP_INVALID", "The original board sleep record has an invalid identity or schema; it has been retained.")
        }
        return saved
    }
    func read(serial: String, firmware: [UInt8], productID: Int = 0x1028) throws -> BoardSleepBackup {
        let saved = try readRetained()
        guard !serial.isEmpty, saved.serial == serial, saved.productID == productID else {
            throw failure("SLEEP_BACKUP_DEVICE_MISMATCH", "The board sleep record belongs to a different keyboard. No sleep setting was written.")
        }
        guard firmware.count == 8, Array(saved.firmware.prefix(6)) == Array(firmware.prefix(6)) else {
            throw failure("SLEEP_BACKUP_FIRMWARE_MISMATCH", "The firmware differs from the board sleep record. No sleep setting was written.")
        }
        return saved
    }
    private func writeNew(_ data: Data, to destination: URL) throws {
        let directory = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let temporary = directory.appendingPathComponent(".sleep-\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try data.write(to: temporary, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
        let file = try FileHandle(forWritingTo: temporary)
        do { try file.synchronize(); try file.close() } catch { try? file.close(); throw error }
        // link is an atomic no-replace publication: never replace an original
        // that appeared after the initial existence check.
        guard Darwin.link(temporary.path, destination.path) == 0 else {
            throw failure("SLEEP_BACKUP_SAVE_FAILED", "Cannot safely publish the original board sleep record; no sleep setting was written.")
        }
        let descriptor = Darwin.open(directory.path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { throw failure("SLEEP_BACKUP_SAVE_FAILED", "Cannot sync the board sleep record directory.") }
        defer { Darwin.close(descriptor) }
        guard Darwin.fsync(descriptor) == 0, try Data(contentsOf: destination) == data else {
            throw failure("SLEEP_BACKUP_SAVE_FAILED", "The durable board sleep record did not verify; it has been retained.")
        }
    }
    func save(_ record: BoardSleepBackup) throws {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try writeNew(encoder.encode(record), to: url)
    }
    func archive(_ record: BoardSleepBackup) throws -> URL {
        guard try read(serial: record.serial, firmware: record.firmware, productID:record.productID) == record else {
            throw failure("SLEEP_BACKUP_CHANGED", "The original board sleep record changed; it has been retained.")
        }
        let bytes = try Data(contentsOf: url)
        guard try JSONDecoder().decode(BoardSleepBackup.self, from: bytes) == record else {
            throw failure("SLEEP_BACKUP_CHANGED", "The original board sleep record changed before archival.")
        }
        let directory = url.deletingLastPathComponent().appendingPathComponent("board-sleep-recovery-history")
        let destination = directory.appendingPathComponent("board-sleep-\(UUID().uuidString).json")
        try writeNew(bytes, to: destination)
        return destination
    }
}

// Older helpers kept every Air75 original beside the unprofiled lighting file.
// Pin that directory to its original owner in place, so an interrupted upgrade
// never splits lighting, sleep and key originals across two directories.
enum Air75JournalScope {
    private static var uncertain: BridgeError {
        failure("BACKUP_SCOPE_UNCERTAIN", "无法确认 Air75 V3 恢复记录的归属，已保留原件并暂停设置写入。")
    }

    static func trusted(_ serial: String) -> Bool {
        let value = serial.lowercased()
        let generic = ["012345abcdef", "0123456789abcdef", "123456789", "1234567890", "unknown", "default", "none", "n/a", "null", "serialnumber", "serial number", "air75 v3", "nuphy air75 v3", "air75-v3", "air75v3", "nuphy"]
        return !serial.isEmpty && serial == serial.trimmingCharacters(in: .whitespacesAndNewlines) &&
            serial.utf8.count <= 128 && !serial.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) &&
            Set(value).count > 1 && !generic.contains(value) && !value.hasPrefix("generic") &&
            !value.hasPrefix("nuphy keybord") && !value.hasPrefix("nuphy keyboard")
    }

    private static func digest(_ serial: String) -> String {
        SHA256.hash(data: Data(serial.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    // Distinguish absence from a protected file, broken link or unreadable
    // directory. Never publish an empty baseline on a failed read.
    private static func existingFile(_ url: URL) throws -> Data? {
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw uncertain
        }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var stat = Darwin.stat()
        guard fstat(fd, &stat) == 0, stat.st_mode & S_IFMT == S_IFREG, stat.st_size <= 256 * 1024 else { throw uncertain }
        return try file.readToEnd() ?? Data()
    }

    private struct Owner: Codable {
        let schema: Int
        let identity: String
    }
    private struct Records {
        var identities = Set<String>()
        var unverifiedKeys = false
        var unverifiedSettings = false
        var empty: Bool { identities.isEmpty && !unverifiedKeys && !unverifiedSettings }
    }
    private static func records(_ base: URL) throws -> Records {
        let journals = LightingJournals(legacyURL: base)
        let dir = base.deletingLastPathComponent()
        let keys = dir.appendingPathComponent("function-key-backup.json")
        var records = Records()
        for url in [base, journals.url(0), journals.url(1), dir.appendingPathComponent("board-sleep-backup.json"), keys] {
            guard let data = try existingFile(url) else { continue }
            let serial: String
            if url == keys {
                let record = try JSONDecoder().decode(FunctionKeyBackup.self, from: data)
                guard (record.modelId ?? USBKeyboardModel.air75.rawValue) == USBKeyboardModel.air75.rawValue,
                      (record.productID ?? 0x1028) == 0x1028, record.original.count == USBKeyboardModel.air75.keymapKeyCount,
                      record.locationId > 0, record.firmware.count == 6 else { throw uncertain }
                serial = record.serial
            } else if url.lastPathComponent == "board-sleep-backup.json" {
                let record = try BoardSleepJournal.decodeRetained(data)
                guard record.productID == 0x1028 else { throw uncertain }
                serial = record.serial
            } else {
                let record = try journals.decode(data)
                if url != base {
                    guard journals.url(record.lightingProfile ?? 0) == url else { throw uncertain }
                }
                serial = record.serial
            }
            if trusted(serial) { records.identities.insert(digest(serial)) }
            else if url == keys { records.unverifiedKeys = true }
            else { records.unverifiedSettings = true }
        }
        guard records.identities.count <= 1,
              records.identities.isEmpty || (!records.unverifiedKeys && !records.unverifiedSettings) else { throw uncertain }
        return records
    }

    private static func readOwner(_ url: URL) throws -> String? {
        guard let data = try existingFile(url) else { return nil }
        guard let saved = try? JSONDecoder().decode(Owner.self, from: data), saved.schema == 1,
              saved.identity.utf8.count == 64, saved.identity.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { throw uncertain }
        return saved.identity
    }

    private static func bind(_ proposed: String, at url: URL) throws -> String {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let temp = dir.appendingPathComponent(".air75-owner-\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: temp) }
        try JSONEncoder().encode(Owner(schema: 1, identity: proposed)).write(to: temp, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temp.path)
        let file = try FileHandle(forWritingTo: temp)
        defer { try? file.close() }
        try file.synchronize()
        guard Darwin.link(temp.path, url.path) == 0 || errno == EEXIST else { throw uncertain }
        let directoryFD = Darwin.open(dir.path, O_RDONLY | O_CLOEXEC | O_DIRECTORY)
        guard directoryFD >= 0 else { throw uncertain }
        defer { Darwin.close(directoryFD) }
        guard Darwin.fsync(directoryFD) == 0, let owner = try readOwner(url) else { throw uncertain }
        return owner
    }

    // The reviewed firmware upgrade replaces a generic descriptor with a
    // per-board serial. Only its explicit, full-keymap F4 confirmation may
    // reference the old directory. New RGB, sleep and key leases stay scoped.
    static func confirmedUpgradeCandidate(base: URL, selected: URL, serial: String, firmware: [UInt8]) throws -> URL? {
        guard selected != base, S4.isAirLinkFirmware(firmware),
              serial.range(of: "^[A-F0-9]{12}$", options: .regularExpression) != nil else { return nil }
        let local = selected.deletingLastPathComponent().appendingPathComponent("function-key-backup.json")
        let legacy = base.deletingLastPathComponent().appendingPathComponent("function-key-backup.json")
        guard try existingFile(local) == nil, let data = try existingFile(legacy) else { return nil }
        let saved = try JSONDecoder().decode(FunctionKeyBackup.self, from: data)
        guard saved.serial == "NuPhy Keybord 0720", saved.firmware == [23,0,1,170,6,0],
              saved.assignments == [FunctionKeyAssignment(position:4,target:61)] else { return nil }
        return legacy
    }

    static func select(base: URL, serial: String) throws -> URL {
        do {
            let root = base.deletingLastPathComponent()
            let ownerFile = base.deletingPathExtension().appendingPathExtension("air75-owner.json")
            let legacy = try records(base)
            guard !legacy.unverifiedSettings else { throw uncertain }
            let identity = trusted(serial) ? digest(serial) : nil
            let devices = root.appendingPathComponent("devices", isDirectory: true)
            let directory = devices.appendingPathComponent("air75-v3-1028-" + (identity ?? "unverified"), isDirectory: true)
            // Disallow two apparent scopes resolving to the same physical directory.
            for node in [devices, directory] {
                var info = Darwin.stat()
                if lstat(node.path, &info) == 0 {
                    guard info.st_mode & S_IFMT == S_IFDIR else { throw uncertain }
                } else if errno != ENOENT { throw uncertain }
            }
            let scoped = directory.appendingPathComponent(base.lastPathComponent)
            let stored = try records(scoped)
            let legacyIdentity = legacy.identities.first
            var owner = try readOwner(ownerFile)
            if owner == nil, let proposed = legacyIdentity ?? (legacy.empty && stored.empty ? identity : nil) {
                owner = try bind(proposed, at: ownerFile)
            }
            if let owner {
                guard legacyIdentity == nil || legacyIdentity == owner,
                      !legacy.unverifiedKeys else { throw uncertain }
                if owner == identity {
                    guard stored.empty else { throw uncertain }
                    return base
                }
            }
            // A previously used scoped directory may survive loss of the marker.
            // An unlabelled F4-only original still has the separately verified,
            // explicitly confirmed recovery flow. RGB/wake/sleep have no such flow.
            if owner == nil, identity == nil {
                if legacy.unverifiedKeys || (legacy.empty && stored.empty) {
                    guard stored.empty else { throw uncertain }
                    return base
                }
            }
            guard !stored.unverifiedSettings, stored.identities.allSatisfy({ $0 == identity }),
                  !stored.unverifiedKeys || identity == nil else { throw uncertain }
            return scoped
        } catch { throw uncertain }
    }
}

final class Air75Device {
    private let baseBackupURL: URL
    private var selectedAir75Base: URL?
    private var historicalAirFunctionKey: URL?
    private var scopeCheckedOnHandle = false
    private var canReadAttachedScope: Bool { model != .air75 || !connected || scopeCheckedOnHandle }
    var systemKeyMappingURL: URL { baseBackupURL.deletingLastPathComponent().appendingPathComponent("key-mapping-backup.json") }
    private(set) var model: USBKeyboardModel = .air75
    private(set) var productID: Int = 0x1028
    var journals: LightingJournals {
        let base: URL
        if model == .air75 { base = selectedAir75Base ?? baseBackupURL }
        else {
            let identity = journalIdentity
            base = baseBackupURL.deletingLastPathComponent().appendingPathComponent("devices/\(model.rawValue)-\(String(productID,radix:16))-\(identity)").appendingPathComponent(baseBackupURL.lastPathComponent)
        }
        return LightingJournals(legacyURL: base, model: model, productID: productID)
    }
    var keyLedCount: Int { model.keyCount }
    var customColorScale: Int { S4.stateLength(firmware, model: model) == 22 ? 200 : 255 }
    var backupURL: URL { journals.url(lightingProfile) }
    var functionKeyBackupURL: URL { historicalAirFunctionKey ?? journals.legacyURL.deletingLastPathComponent().appendingPathComponent("function-key-backup.json") }
    // Keep all keyboard originals in the same physical-device directory.
    var boardSleepJournal: BoardSleepJournal { BoardSleepJournal(url: journals.legacyURL.deletingLastPathComponent().appendingPathComponent("board-sleep-backup.json")) }
    private var locationId: Int { testExchange == nil ? device.flatMap { propertyInt($0,kIOHIDLocationIDKey) } ?? 0 : testLocation?() ?? 1 }
    var hasFunctionKeyBackup: Bool { canReadAttachedScope && FileManager.default.fileExists(atPath:functionKeyBackupURL.path) }
    private var manager: IOHIDManager?
    private var lockFD: Int32 = -1
    private var device: IOHIDDevice?
    private var inputBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
    private var replies = [[UInt8]]()
    private var removed = false
    private var key: UInt8 = 0
    private var lightingProfile: UInt8 = 0
    private var serial = ""
    private var hidCountryCode = 0
    private var keycapDeviceId: String?
    private var journalIdentity = "unidentified"
    private var backup: LightingBackup?
    private var mutationAttempted = false
    private var functionKeyMutationAttempted = false
    private var sleepMutationAttempted = false
    private var sleepLeaseGeneration: UInt64?
    private var sleepLeaseOriginal: BoardSleepBackup?
    private var firstPaintVerified = false
    private var lastPaint: [UInt8]?
    private var lastRGBWriteAt: TimeInterval?
    private var protocolReady = false
    private var lastIdentityReadAt: TimeInterval?
    private var identified = false
    private var compatibilityError: BridgeError?
    private var keyRecoveryError: BridgeError?
    private var connectionGeneration: UInt64 = 0
    private var functionKeyOwnerConnection: UInt64?
    private struct FunctionKeyRecoveryPreview {
        let token: String
        let journal: Data
        let saved: FunctionKeyBackup
        let mac: [Int]
        let firmware: [UInt8]
        let serial: String
        let location: Int
        let generation: UInt64
        let action: String
    }
    private var functionKeyRecoveryPreview: FunctionKeyRecoveryPreview?
    private var ownsCurrentFunctionKeyLease: Bool { functionKeyMutationAttempted && functionKeyOwnerConnection == connectionGeneration }
    var keyRecovery: [String:Any] {
        let pending = hasFunctionKeyBackup || functionKeyMutationAttempted
        let lost=hasLostFunctionKeyRecovery
        let active = pending && connected && ownsCurrentFunctionKeyLease && keyRecoveryError == nil
        let status = !pending ? "none" : lost ? "blocked" : active ? "active" : keyRecoveryError.map { ["KEY_LEASE_CONFIRMATION_REQUIRED","KEY_LEASE_DEVICE"].contains($0.code) ? "confirmationRequired" : "blocked" } ?? "confirmationRequired"
        let code:Any,message:Any
        if lost {code="KEY_LEASE_BACKUP";message="本进程曾修改 F4，但原恢复记录缺失，无法确认恢复；已停止后续键位修改。"}
        else if let error=keyRecoveryError {code=error.code;message=error.message}
        else if pending && !active {code="KEY_LEASE_CONFIRMATION_REQUIRED";message="检测到上次功能键适配记录，请确认当前仍是原键盘后恢复。其他功能可继续使用。"}
        else {code=NSNull();message=NSNull()}
        return ["status":status,"pending":pending,"blocking":pending && !active,"ownsCurrentHandle":ownsFunctionKeyChanges,
                "unownedHistory":pending && !ownsCurrentFunctionKeyLease && !lost,
                "requiresSameKeyboardConfirmation":pending && !active && !lost,
                "errorCode":code,"error":message]
    }
    // In-process self-tests can exercise the complete session lifecycle without
    // opening IOKit. No JSON command or environment variable enables this seam.
    private let testExchange: (([UInt8]) throws -> [UInt8])?
    private let testLocation: (() -> Int)?
    private let testSerial: (() -> String)?
    private let testUptime: (() -> TimeInterval)?
    private var functionKeyDeadline: TimeInterval?
    private var restoreExpectedProfile: UInt8?
    private var profileRecoveryPending = false
    private var recoveryProfile: UInt8?
    private var transactionUptime: TimeInterval {testUptime?() ?? ProcessInfo.processInfo.systemUptime}
    private var testConnected = false
    private(set) var firmware = [UInt8]()
    private(set) var ledCount = 0
    private(set) var armed = false
    var connected: Bool { (testExchange == nil ? device != nil : testConnected) && !removed }
    var controlReady: Bool { connected && protocolReady }
    var ownsChanges: Bool { mutationAttempted }
    var ownsFunctionKeyChanges: Bool { connected && ownsCurrentFunctionKeyLease }
    var hasLostFunctionKeyRecovery: Bool { functionKeyMutationAttempted && !hasFunctionKeyBackup }
    var recoveryPending: Bool { canReadAttachedScope && (backup != nil || journals.hasLegacy || FileManager.default.fileExists(atPath: backupURL.path)) }
    var deferredProfiles: [UInt8] { canReadAttachedScope ? journals.profiles.filter { $0 != lightingProfile } : [] }
    var hasPendingBackups: Bool { recoveryPending || !deferredProfiles.isEmpty }
    var boardSleepLeasePending: Bool { canReadAttachedScope && (((model == .air75 || model == .kick75) && boardSleepJournal.exists) || sleepMutationAttempted) }
    private var supportsBoardSleepLease: Bool { model.supportsBoardSleep(firmware) && supportsConnectionWake && !serial.isEmpty }
    private var boardSleepLeaseStatus: [String: Any] {
        ["supported":supportsBoardSleepLease,"active":connected && sleepLeaseGeneration == connectionGeneration && boardSleepLeasePending,
         "pending":boardSleepLeasePending,"ownsChanges":sleepMutationAttempted,
         "backupPath":boardSleepJournal.url.path]
    }

    init(backupURL: URL, testModel: USBKeyboardModel = .air75, testLocation: (() -> Int)? = nil, testSerial: (() -> String)? = nil, testUptime: (() -> TimeInterval)? = nil, testExchange: (([UInt8]) throws -> [UInt8])? = nil) {
        baseBackupURL = backupURL
        model = testModel; productID = [USBKeyboardModel.air75:0x1028,.air75ISO:0x102a,.air75JIS:0x1029,.kick75:0x1026,.node75LP:0x1030,.node75HP:0x1031,.node100LP:0x1037,.node100HP:0x1036,.air65:0x102b,.air100:0x102d][testModel]!
        self.testExchange = testExchange; self.testLocation = testLocation; self.testSerial = testSerial; self.testUptime = testUptime
    }
    deinit { closeTransport(); inputBuffer.deallocate() }

    func receive(_ report: UnsafeMutablePointer<UInt8>, count: Int, result: IOReturn, reportID: UInt32) {
        guard result == kIOReturnSuccess, count == 64, reportID == 0 else { return }
        replies.append(Array(UnsafeBufferPointer(start: report, count: count)))
        if replies.count > 64 { replies.removeFirst(replies.count - 64) }
    }
    func didRemove() {
        removed = true; armed = false
        emit(["event": "disconnected", "needsRestore": recoveryPending,
              "message": "Keyboard disconnected; its lighting backup has been retained."])
    }
    private func propertyInt(_ device: IOHIDDevice, _ name: String) -> Int? {
        (IOHIDDeviceGetProperty(device, name as CFString) as? NSNumber)?.intValue
    }
    private func requireConnected() throws {
        guard connected else { throw failure("NOT_CONNECTED", "Connect Air75 V3 or Kick75 by USB first.") }
    }
    // Some devices set the HID country only on the typing interface. Enumerate
    // descriptors for this physical USB location without opening an input device.
    private func readKeycapCountry(_ selected: IOHIDDevice, product: Int, location: Int) -> Int {
        let vendorCountry = propertyInt(selected, kIOHIDCountryCodeKey) ?? 0
        guard location != 0 else { return vendorCountry }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let match: [String:Any] = [kIOHIDVendorIDKey:0x19f5,kIOHIDProductIDKey:product,
                                   kIOHIDLocationIDKey:location,kIOHIDTransportKey:"USB",
                                   kIOHIDPrimaryUsagePageKey:1,kIOHIDPrimaryUsageKey:6]
        IOHIDManagerSetDeviceMatching(manager, match as CFDictionary)
        let keyboards = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
        let codes = Set(([vendorCountry] + keyboards.compactMap { propertyInt($0,kIOHIDCountryCodeKey) }).filter { $0 > 0 })
        return codes.count == 1 ? codes.first! : 0
    }
    private func adoptConnectionIdentity(_ nextModel:USBKeyboardModel,_ nextProduct:Int,_ nextSerial:String,_ nextLocation:Int) {
        if Air75JournalScope.trusted(nextSerial) {
            let identity = "NuPhy-keycaps-v1|19f5|\(nextProduct)|\(nextSerial)"
            keycapDeviceId = SHA256.hash(data: Data(identity.utf8)).map { String(format:"%02x",$0) }.joined()
        } else { keycapDeviceId = nil }
        let nextIdentity = nextSerial.isEmpty ? "location-\(nextLocation)" : nextSerial.utf8.map { String(format:"%02x",$0) }.joined()
        scopeCheckedOnHandle = false
        historicalAirFunctionKey = nil
        if nextProduct != productID || nextSerial != serial || nextIdentity != journalIdentity ||
            (nextModel == .air75 && !Air75JournalScope.trusted(nextSerial)) {
            // Keep the old namespace on disk, but never carry its in-memory
            // ownership into another namespace (including empty-serial ports).
            backup=nil;mutationAttempted=false;functionKeyMutationAttempted=false;functionKeyOwnerConnection=nil
            firstPaintVerified=false;lastPaint=nil;firmware=[];keyRecoveryError=nil
            selectedAir75Base=nil;recoveryProfile=nil;profileRecoveryPending=false;lightingProfile=0;restoreExpectedProfile=nil
            sleepMutationAttempted=false;sleepLeaseGeneration=nil;sleepLeaseOriginal=nil
        }
        model=nextModel;productID=nextProduct;serial=nextSerial;journalIdentity=nextIdentity
        connectionGeneration += 1
    }
    private func openTransport() throws {
        guard !hasLostFunctionKeyRecovery else {throw failure("KEY_LEASE_BACKUP","本进程修改过 F4，但原恢复记录缺失，无法确认恢复；已停止重新连接。")}
        closeTransport()
        if testExchange != nil {
            let nextSerial = testSerial?() ?? "self-test"
            adoptConnectionIdentity(model,productID,nextSerial,testLocation?() ?? 1)
            testConnected=true;return
        }
        lockFD = Darwin.open("/tmp/air75-studio-hid-\(getuid()).lock", O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        guard lockFD >= 0, flock(lockFD, LOCK_EX | LOCK_NB) == 0 else {
            if lockFD >= 0 { Darwin.close(lockFD); lockFD = -1 }
            throw failure("HID_IN_USE", "Another Air75 Studio helper already owns the keyboard connection.")
        }
        let m = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matches = USBKeyboardModel.productIDs.map { product in
            [kIOHIDVendorIDKey: 0x19f5, kIOHIDProductIDKey: product, kIOHIDTransportKey:"USB",
             kIOHIDPrimaryUsagePageKey: 1, kIOHIDPrimaryUsageKey: 0] as [String:Any]
        }
        IOHIDManagerSetDeviceMatchingMultiple(m, matches as CFArray)
        // Matching enumerates without opening HID (as in Bluetooth discovery).
        // Frequent absent-device checks must not open/close every HID interface
        // or register input callbacks. Open only after one candidate is found.
        guard let all = IOHIDManagerCopyDevices(m) as? Set<IOHIDDevice> else {
            closeTransport(); throw failure("DEVICE_NOT_FOUND", "等待键盘连接：请连接支持的 NuPhy 键盘，并切到有线模式。")
        }
        let candidates = all.filter {
            USBKeyboardModel.identify(vendor: propertyInt($0, kIOHIDVendorIDKey) ?? 0, product: propertyInt($0, kIOHIDProductIDKey) ?? 0) != nil &&
            propertyInt($0, kIOHIDPrimaryUsagePageKey) == 1 && propertyInt($0, kIOHIDPrimaryUsageKey) == 0 &&
            propertyInt($0, kIOHIDMaxInputReportSizeKey) == 64 && propertyInt($0, kIOHIDMaxOutputReportSizeKey) == 64
        }
        guard !candidates.isEmpty else {
            closeTransport(); throw failure("DEVICE_NOT_FOUND", "等待键盘连接：请连接支持的 NuPhy 键盘，并切到有线模式。")
        }
        guard candidates.count == 1, let selected = candidates.first else {
            closeTransport()
            throw failure("DEVICE_AMBIGUOUS", "检测到多把支持的键盘，请仅用数据线连接要使用的一把。")
        }
        manager = m
        IOHIDManagerScheduleWithRunLoop(m, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
        let opened = IOHIDManagerOpen(m, IOOptionBits(kIOHIDOptionsTypeNone))
        guard opened == kIOReturnSuccess else {
            closeTransport()
            throw failure("HID_PERMISSION", "Cannot open the vendor HID interface (\(String(format: "0x%08x", opened))). Check Input Monitoring and close NuPhyIO.")
        }
        let nextProduct = propertyInt(selected,kIOHIDProductIDKey) ?? 0
        let nextModel = USBKeyboardModel.identify(vendor: 0x19f5, product: nextProduct)!
        let nextSerial = IOHIDDeviceGetProperty(selected, kIOHIDSerialNumberKey as CFString) as? String ?? ""
        let location = propertyInt(selected,kIOHIDLocationIDKey) ?? 0
        adoptConnectionIdentity(nextModel,nextProduct,nextSerial,location)
        hidCountryCode = nextModel == .air75ISO ? readKeycapCountry(selected,product:nextProduct,location:location) : 0
        device=selected;removed=false
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(selected, inputBuffer, 64, { context, result, _, _, reportID, report, count in
            guard let context = context else { return }
            Unmanaged<Air75Device>.fromOpaque(context).takeUnretainedValue().receive(report, count: count, result: result, reportID: reportID)
        }, context)
        IOHIDDeviceRegisterRemovalCallback(selected, { context, _, _ in
            guard let context = context else { return }
            Unmanaged<Air75Device>.fromOpaque(context).takeUnretainedValue().didRemove()
        }, context)
        pump(0.02)
    }
    private func closeTransport() {
        if let d = device {
            IOHIDDeviceRegisterInputReportCallback(d, inputBuffer, 64, nil, nil)
            IOHIDDeviceRegisterRemovalCallback(d, nil, nil)
        }
        if let m = manager {
            IOHIDManagerUnscheduleFromRunLoop(m, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
            IOHIDManagerClose(m, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        device = nil; manager = nil; replies.removeAll(); removed = false; armed = false; lastRGBWriteAt = nil; protocolReady = false
        identified = false; compatibilityError = nil; functionKeyRecoveryPreview = nil
        testConnected = false
        if lockFD >= 0 { flock(lockFD, LOCK_UN); Darwin.close(lockFD); lockFD = -1 }
    }
    private func exchange(_ frame: [UInt8], timeout: TimeInterval = 0.65) throws -> [UInt8] {
        try requireConnected()
        func remainingBudget() throws -> TimeInterval {
            guard let deadline=functionKeyDeadline else {return timeout}
            let remaining=deadline-transactionUptime
            guard remaining>0 else {throw failure("KEY_LEASE_TIMEOUT","功能键操作已超时，原键位记录已保留；未继续修改键盘。")}
            return min(timeout,remaining)
        }
        _ = try remainingBudget()
        if let testExchange = testExchange {
            let reply=try testExchange(frame)
            _ = try remainingBudget()
            return reply
        }
        guard let d = device else { throw failure("NOT_CONNECTED", "Connect Air75 V3 or Kick75 by USB first.") }
        // Flush already delivered reports. Never resend an uncertain write or
        // send undocumented opcodes to unstick a desynchronized session.
        pump(0.001)
        replies.removeAll(keepingCapacity: true)
        let frameBudget=try remainingBudget()
        // Count the synchronous send against this frame and the whole command.
        // Starting a new wait after SetReport would renew a nearly spent budget.
        let deadline = ProcessInfo.processInfo.systemUptime + frameBudget
        let sent = frame.withUnsafeBufferPointer {
            IOHIDDeviceSetReport(d, kIOHIDReportTypeOutput, CFIndex(0), $0.baseAddress!, 64)
        }
        _ = try remainingBudget()
        guard sent == kIOReturnSuccess else {
            throw failure("HID_WRITE_FAILED", "HID output failed (\(String(format: "0x%08x", sent))); reconnect the cable and close other lighting apps.")
        }
        while ProcessInfo.processInfo.systemUptime < deadline {
            if removed { throw failure("DISCONNECTED", "Keyboard unplugged during a transaction; backup retained.") }
            while !replies.isEmpty {
                let reply = replies.removeFirst()
                guard reply.count == 64, reply[0] == 0xaa, reply[1] == frame[1] else { continue }
                // Ignore stale or unrelated replies until this transaction's
                // deadline. D2/B2 chunks share opcodes but have different routes.
                do {
                    try S4.validate(reply, command: frame[1])
                    if frame[1] != 0xa1 {
                        _ = try S4.decode(reply, command: frame[1], length: Int(frame[4] ^ key),
                                          address: Int(frame[5] ^ key) | Int(frame[6] ^ key) << 8,
                                          handle: frame[7] ^ key, key: key)
                    }
                } catch { diagnostic("Ignored unmatched HID reply: \(error)");continue }
                // Late success is also a timeout. Keep this outside the
                // malformed-reply catch so it cannot be ignored or renewed.
                _ = try remainingBudget()
                guard ProcessInfo.processInfo.systemUptime < deadline else {break}
                return reply
            }
            _ = CFRunLoopRunInMode(.defaultMode, 0.002, true)
        }
        _ = try remainingBudget()
        throw failure("HID_TIMEOUT", "No valid \(String(format: "%02X", frame[1])) response. Stop other HID clients and reconnect; no blind write retry was performed.")
    }
    private func request(_ command: UInt8, length: Int, address: Int = 0, payload: [UInt8] = []) throws -> [UInt8] {
        if [UInt8(0xb3),0xd6,0xd8,0xf5].contains(command), let expected = restoreExpectedProfile {
            try refreshLightingProfile()
            try requireExpectedLightingProfile(expected)
        }
        if [UInt8(0xb3),0xd6,0xd8,0xf5].contains(command), !protocolReady {
            throw compatibilityError ?? failure("UNSUPPORTED_PROTOCOL", "键盘尚未通过兼容性检查，未修改任何键盘设置。请先通过 NuPhyIO 检查固件。")
        }
        if [UInt8(0xf3),0xf5].contains(command), !supportsBoardSleepLease {
            throw failure("SLEEP_UNSUPPORTED", "Board sleep control requires a qualified Air75 V3 or Kick75 USB firmware with a nonempty serial.")
        }
        let handle = [UInt8(0xd5),0xd6,0xd8].contains(command) ? lightingProfile : 0
        let frame = try S4.frame(command: command, length: length, address: address, payload: payload, handle: handle, key: key)
        let raw = try exchange(frame)
        return try S4.decode(raw, command: command, length: length, address: address, handle: handle, key: key)
    }
    private func refreshLightingProfile() throws {
        let geometry = try request(0xa0, length: 8)
        guard model.validGeometry(geometry) else {
            diagnostic("Geometry probe \(model.rawValue): \(geometry)")
            throw failure("UNSUPPORTED_PROTOCOL", "正在重新连接键盘，请稍候。")
        }
        lightingProfile = geometry[0]
    }
    private func verifyLightingProfileForWrite() throws {
        try refreshVerifiedIdentity()
        try refreshLightingProfile()
        if let saved = backup, Array(saved.firmware.prefix(6)) != Array(firmware.prefix(6)) {
            armed = false
            throw failure("BACKUP_FIRMWARE_MISMATCH", "固件与恢复记录不一致，已保留备份并停止写入。请重新连接键盘。")
        }
        if let saved = backup, (saved.lightingProfile ?? 0) != lightingProfile {
            armed = false
            throw failure("LIGHTING_PROFILE_CHANGED", "键盘档位已改变，请重新播放灯效。")
        }
    }
    private func selectRecoveryProfile(reconnected: Bool = false) throws {
        let changedProfile = recoveryProfile != nil && recoveryProfile != lightingProfile
        defer { recoveryProfile = lightingProfile }
        try journals.migrateLegacy(serial: serial)
        if let saved = backup, (saved.lightingProfile ?? 0) != lightingProfile {
            // The old profile's durable journal stays on disk. Drop only the
            // live ownership, so a new session can use its own profile safely.
            backup = nil; mutationAttempted = false; armed = false; profileRecoveryPending = false
            firstPaintVerified = false; lastPaint = nil
        }
        if backup == nil, FileManager.default.fileExists(atPath: backupURL.path) {
            backup = try loadBackup(); profileRecoveryPending = changedProfile
        }
        if let saved = backup, Array(saved.firmware.prefix(6)) != Array(firmware.prefix(6)) {
            guard protocolReady, !mutationAttempted || reconnected else {
                throw failure("BACKUP_FIRMWARE_MISMATCH", "固件与恢复记录不一致，已保留备份并停止写入。请重新连接键盘。")
            }
            // Firmware updates can change the configuration schema. Keep the
            // old journal as history instead of writing old settings into the
            // new firmware. Its currently read settings become the new baseline.
            let archived = try journals.archiveBeforeFirmwareChange(saved, serial: serial)
            diagnostic("Prior firmware recovery record preserved at \(archived.path)")
            backup = nil; mutationAttempted = false; armed = false
            firstPaintVerified = false; lastPaint = nil; lastRGBWriteAt = nil
        }
    }
    private func readIdentity() throws {
        let initial = try S4.frame(command: 0xa1, length: 8, key: 0)
        let raw = try exchange(initial)
        let (newKey, newFirmware) = try S4.identify(raw)
        // Trailing A1 bytes are reserved/session data, not the firmware version.
        if Array(firmware.prefix(6)) != Array(newFirmware.prefix(6)) { protocolReady = false }
        key = newKey; firmware = newFirmware
        identified = true
        lastIdentityReadAt = transactionUptime
    }
    private func refreshVerifiedIdentity(force: Bool = false) throws {
        if protocolReady && (force || transactionUptime - (lastIdentityReadAt ?? 0) >= 4) {
            try readIdentity()
            if !protocolReady {
                armed = false
                compatibilityError = failure("SESSION_CHANGED", "键盘固件已更换，正在重新检测灯光。")
            }
        }
        guard protocolReady else { throw compatibilityError ?? failure("UNSUPPORTED_PROTOCOL", "正在重新连接键盘，请稍候。") }
    }
    private func identify() throws {
        try readIdentity()
        do {try verifyLEDCount()} catch {protocolReady=false;throw error}
    }
    private func verifyLEDCount() throws {
        let countFrame = try S4.frame(command: 0xd1, length: S4.ledCountLength, key: key)
        let reply=try exchange(countFrame)
        // Retain the observed count for diagnostics, never as permission to
        // paint it. The expected model-specific total must still validate.
        ledCount=Int(try S4.decode(reply,command:0xd1,length:S4.ledCountLength,key:key)[0])
        _ = try S4.decodeLEDCount(reply,key:key,expected:model.totalCount)
    }
    func connect() throws -> [String: Any] {
        if !connected {
            try openTransport()
        }
        // A separate configurator may have changed the in-RAM session key.
        // Refresh it using read-only A1 rather than mutating the key with EE.
        // A1 identity/firmware discovery must remain available when an older
        // firmware cannot pass the lighting route. No writes are enabled here.
        do { try readIdentity() } catch { closeTransport(); throw error }
        protocolReady = false; compatibilityError = nil;ledCount=0
        var state = [UInt8]()
        var probeFailure: Error?
        for attempt in 0..<3 {
            do {
                if attempt > 0 { pump(0.08 * Double(attempt)); try readIdentity() }
                let probeKey = key, probeFirmware = Array(firmware.prefix(6))
                try verifyLEDCount()
                state = try readState()
                _ = try readRGB() // Validate the complete D2 route before allowing writes.
                try readIdentity()
                guard key == probeKey, Array(firmware.prefix(6)) == probeFirmware else {
                    throw failure("SESSION_CHANGED", "键盘连接正在恢复，请稍候。")
                }
                protocolReady = true; probeFailure = nil; break
            } catch {
                probeFailure = error
                diagnostic("Read-only connection probe \(attempt + 1) failed: \(error)")
                if !connected || !S4.retryableProbe(error) { break }
            }
        }
        if let error = probeFailure {
            protocolReady = false; armed = false
            compatibilityError = (error as? BridgeError) ?? failure("PROTOCOL_PROBE_FAILED", error.localizedDescription)
            return connectionSnapshot()
        }
        // A successfully reprobed firmware is a new lighting session even if
        // this helper controlled the pre-upgrade firmware. Retire that ownership
        // only here, after A1/A0/D1/D5/D2 all validate; status/restore still block.
        do {
            if model == .air75 && !scopeCheckedOnHandle {
                let scoped = try Air75JournalScope.select(base: baseBackupURL, serial: serial)
                historicalAirFunctionKey = try Air75JournalScope.confirmedUpgradeCandidate(
                    base: baseBackupURL, selected: scoped, serial: serial, firmware: firmware)
                selectedAir75Base = scoped
                scopeCheckedOnHandle = true
            }
            try selectRecoveryProfile(reconnected: true)
        }
        catch {
            protocolReady = false; armed = false
            compatibilityError = (error as? BridgeError) ?? failure("RECOVERY_CHECK_FAILED", error.localizedDescription)
            return connectionSnapshot()
        }
        // An old F4 record is independent of the validated RGB protocol. A
        // changed USB attachment must not silently claim another physical board.
        keyRecoveryError = nil
        if hasFunctionKeyBackup {
            do {
                // An already-original map needs no recovery write or physical
                // identity claim. Retire only that exact, read-verified record.
                if !ownsCurrentFunctionKeyLease { _ = try archiveObservedOriginalFunctionKeyHistory() }
                if hasFunctionKeyBackup { _ = try restoreFunctionKey() }
            }
            catch { keyRecoveryError = (error as? BridgeError) ?? failure("KEY_RECOVERY_REQUIRED",error.localizedDescription) }
        }
        var result=connectionSnapshot(state:state)
        result["originalState"]=state
        return result
    }
    private var capabilities: [String: Any] {
        ["perKey": protocolReady && S4.supportsPerKey(firmware, model: model), "sideWholeZone": protocolReady && model.supportsSideControl,
         "sidePixels": false, "mainWholeZone": protocolReady, "stockEffects": protocolReady && model == .kick75, "perKeyFirmwareRequired": model.minimumFirmware, "functionKeyAdaptation": protocolReady && model.supportsFunctionKeyAdaptation(firmware), "protocol": model.protocolName, "stateBytes": S4.stateLength(firmware, model: model) ?? 0,
         "readProbeVerified": protocolReady, "connectionWake": supportsConnectionWake,"boardSleepLease":supportsBoardSleepLease]
    }
    private var supportsConnectionWake: Bool {
        connected && protocolReady && ledCount == model.totalCount &&
            model.supportsWakeAnimation(firmware) && S4.supportsPerKey(firmware,model:model)
    }
    private func requireBoardSleepSupport(refreshIdentity: Bool = false) throws {
        try requireConnected()
        if refreshIdentity { try identify() }
        guard supportsBoardSleepLease else {
            throw failure("SLEEP_UNSUPPORTED", "Board sleep control requires a qualified Air75 V3 or Kick75 USB firmware with a nonempty serial.")
        }
    }
    private func readBoardSleepInfo() throws -> [UInt8] {
        let info = try request(0xf3, length: 4)
        guard info.count == 4, info[0] <= 1 else {
            throw failure("SLEEP_REPLY_INVALID", "The board sleep reply has an invalid enable flag; no unverified sleep setting will be written.")
        }
        return info
    }
    func readBoardSleep() throws -> [String:Any] {
        try requireBoardSleepSupport()
        return ["sleepInfo":try readBoardSleepInfo(),"boardSleepLease":boardSleepLeaseStatus,"verified":true]
    }
    private func requireSleepOriginal(_ saved: BoardSleepBackup) throws {
        guard boardSleepJournal.exists, try boardSleepJournal.read(serial: serial, firmware: firmware, productID:productID) == saved,
              sleepLeaseOriginal == nil || sleepLeaseOriginal == saved else {
            throw failure("SLEEP_BACKUP_CHANGED", "The original board sleep record changed or disappeared; no sleep setting was written.")
        }
    }
    private func writeBoardSleepEnable(_ enabled: UInt8, before: [UInt8], saved: BoardSleepBackup) throws -> [UInt8] {
        try requireBoardSleepSupport()
        try requireSleepOriginal(saved)
        guard before.count == 4, before[0] <= 1, enabled <= 1 else { throw failure("SLEEP_REPLY_INVALID", "Invalid board sleep enable transition.") }
        // Recheck immediately before F5. A changed time/reserved byte belongs
        // to the keyboard/another utility and must never be replayed from disk.
        guard try readBoardSleepInfo() == before else {
            throw failure("SLEEP_SETTING_CHANGED", "Board sleep settings changed before the write. No setting was written.")
        }
        let generation = connectionGeneration
        sleepMutationAttempted = true
        let echoed = try request(0xf5, length: 1, payload: [enabled])
        guard echoed == [enabled] else { throw failure("SLEEP_ACK_MISMATCH", "The board did not echo the requested sleep enable flag.") }
        guard connected, generation == connectionGeneration else { throw failure("SESSION_CHANGED", "The keyboard disconnected during board sleep control; the original record is retained.") }
        let observed = try readBoardSleepInfo()
        var target = before; target[0] = enabled
        guard observed == target else {
            diagnostic("Board sleep verify expected=\(target) observed=\(observed)")
            throw failure("SLEEP_VERIFY_FAILED", "The board sleep flag or unowned timing bytes did not verify; the original record is retained.")
        }
        return observed
    }
    func acquireBoardSleepLease(expectedProfile: UInt8? = nil) throws -> [String:Any] {
        try withSleepArmFailureCleanup {
            try withExpectedLightingProfile(expectedProfile) { try acquireBoardSleepLeaseWithinProfile() }
        }
    }
    private func acquireBoardSleepLeaseWithinProfile() throws -> [String:Any] {
        try requireBoardSleepSupport(refreshIdentity: sleepLeaseGeneration != connectionGeneration)
        if sleepMutationAttempted && !boardSleepJournal.exists {
            throw failure("SLEEP_BACKUP_MISSING", "This process changed board sleep but its original record is missing. No new baseline was captured.")
        }
        // Validate an existing original before even considering the already-off
        // fast path. Never recapture zero as the baseline after a crash/unplug.
        let pending = boardSleepJournal.exists ? try boardSleepJournal.read(serial: serial, firmware: firmware, productID:productID) : nil
        if let saved = pending { try requireSleepOriginal(saved) }
        let before = try readBoardSleepInfo()
        if pending == nil && before[0] == 0 {
            return ["sleepInfo":before,"boardSleepLease":boardSleepLeaseStatus,"changed":false,"verified":true,"reason":"alreadyDisabled"]
        }
        let saved: BoardSleepBackup
        if let original = pending { saved = original }
        else {
            saved = BoardSleepBackup(createdAt: ISO8601DateFormatter().string(from: Date()), productID:productID, serial: serial, firmware: firmware, original: before)
            try boardSleepJournal.save(saved)
            try requireSleepOriginal(saved)
        }
        if sleepLeaseGeneration == connectionGeneration, before[0] != saved.installedEnable {
            // Another writer changed our flag during this ownership. Do not
            // fight it by repeatedly disabling sleep behind the user's back.
            _ = try releaseBoardSleepLease()
            throw failure("SLEEP_SETTING_CHANGED", "Board sleep enable changed outside NuPhy Lab. The external setting was preserved.")
        }
        sleepLeaseOriginal = saved
        do {
            let observed = before[0] == 0 ? before : try writeBoardSleepEnable(0, before: before, saved: saved)
            sleepMutationAttempted = sleepMutationAttempted || saved.original[0] != observed[0]
            sleepLeaseGeneration = connectionGeneration
            return ["sleepInfo":observed,"boardSleepLease":boardSleepLeaseStatus,"changed":before[0] != 0,"verified":true]
        } catch {
            let original = error
            do { _ = try releaseBoardSleepLease() }
            catch { throw failure("SLEEP_RESTORE_REQUIRED", "Board sleep control failed: \(original). Restoration also failed: \(error). The original record is retained.") }
            throw original
        }
    }
    func releaseBoardSleepLease() throws -> [String:Any] {
        // F3/F5 are device-global, not Mac/Win lighting fields. The exact
        // product/serial/firmware and saved bytes below still fence recovery;
        // a changed lighting profile must not strand a verified sleep lease.
        let priorExpectedProfile = restoreExpectedProfile
        restoreExpectedProfile = nil
        defer { restoreExpectedProfile = priorExpectedProfile }
        guard boardSleepLeasePending else {
            return ["boardSleepLease":boardSleepLeaseStatus,"changed":false,"restored":false,"verified":true,"reason":"noBoardSleepLease"]
        }
        // Never reconnect solely to restore a board-global setting: an absent
        // handle may have been replaced by another physical keyboard.
        try requireBoardSleepSupport(refreshIdentity: true)
        guard boardSleepJournal.exists else {
            throw failure("SLEEP_BACKUP_MISSING", "The original board sleep record is missing; recovery cannot be confirmed.")
        }
        let saved = try boardSleepJournal.read(serial: serial, firmware: firmware, productID:productID)
        try requireSleepOriginal(saved)
        let before = try readBoardSleepInfo()
        let externalEnable = before[0] != saved.installedEnable && before[0] != saved.original[0]
        let externalTimes = Array(before.dropFirst()) != Array(saved.original.dropFirst())
        var archive: URL?
        if externalEnable || externalTimes { archive = try boardSleepJournal.archive(saved) }
        let changes = !externalEnable && before[0] != saved.original[0]
        let observed = changes ? try writeBoardSleepEnable(saved.original[0], before: before, saved: saved) : before
        // Confirm again before deleting the only active original. Check all
        // four live bytes, retaining externally changed time/reserved values.
        guard try readBoardSleepInfo() == observed else {
            throw failure("SLEEP_SETTING_CHANGED", "Board sleep settings changed during recovery. The original record is retained.")
        }
        try requireSleepOriginal(saved)
        do { try FileManager.default.removeItem(at: boardSleepJournal.url) }
        catch { throw failure("SLEEP_BACKUP_CLEANUP_FAILED", "Board sleep was verified, but its original record could not be retired.") }
        sleepMutationAttempted = false; sleepLeaseGeneration = nil; sleepLeaseOriginal = nil
        return ["sleepInfo":observed,"boardSleepLease":boardSleepLeaseStatus,"changed":changes,"restored":!externalEnable,"verified":true,
                "preservedExternalChange":externalEnable || externalTimes,"historyPath":archive?.path ?? ""]
    }
    private func connectionSnapshot(state: [UInt8]? = nil) -> [String:Any] {
        var result: [String: Any] = ["connected": connected, "armed": armed, "needsRestore": recoveryPending,
                                     "recoveryPending": recoveryPending, "sideRecoveryPending": backup?.sideOnly == true && !mutationAttempted,
                                     "lightingRecoveryPending": profileRecoveryPending && backup != nil && !mutationAttempted,
                                     "deferredProfiles": deferredProfiles, "backupPath": backupURL.path,
                                     "firmware": firmware, "ledCount": ledCount,"expectedLedCount":model.totalCount,
                                     "identified": connected && identified,"firmwareDetectionAvailable": connected && identified,
                                     "readOnly": !protocolReady,"protocolReady": protocolReady,
                                     "unsafeWritesNeeded": mutationAttempted || ownsFunctionKeyChanges || sleepMutationAttempted,"functionKeyRecoveryPending": hasFunctionKeyBackup || hasLostFunctionKeyRecovery,
                                     "unownedFunctionKeyHistory": hasFunctionKeyBackup && !ownsCurrentFunctionKeyLease && !hasLostFunctionKeyRecovery,
                                     "historicalRecoveryLost":hasLostFunctionKeyRecovery,
                                     "boardSleepLease":boardSleepLeaseStatus,
                                     "error": compatibilityError?.message ?? (NSNull() as Any),
                                     "errorCode": compatibilityError?.code ?? (NSNull() as Any),
                                     "permissions": permissionSnapshot(), "keyRecovery": keyRecovery]
        if connected && identified {
            result["model"] = model.name; result["modelId"] = model.rawValue
            result["vendorId"] = 0x19f5; result["productId"] = productID
            result["keycapDeviceId"] = keycapDeviceId as Any? ?? NSNull()
            result["hidCountryCode"] = hidCountryCode
            result["keyLedCount"] = model.keyCount; result["sideLedCount"] = model.sideCount
            result["state"] = state
            result["lightingProfile"] = lightingProfile
            result["firmwareVersion"] = S4.firmwareVersion(firmware)
            result["firmwareHex"] = firmware.map { String(format:"%02x",$0) }.joined(separator:" ")
            result["transport"] = "USB";result["sideIndependent"] = false
            result["capabilities"] = capabilities
        }
        return result
    }
    func status() throws -> [String: Any] {
        var state:[UInt8]?
        if connected && protocolReady {
            do {
                // D5 can still decode with the old layout after an in-place update.
                try refreshVerifiedIdentity(force: !S4.supportsPerKey(firmware, model: model))
                state = try readState()
                try selectRecoveryProfile()
            }
            catch {
                protocolReady = false;armed = false
                compatibilityError=(error as? BridgeError) ?? failure("PROTOCOL_PROBE_FAILED",error.localizedDescription)
            }
        }
        return connectionSnapshot(state:state)
    }
    func readState() throws -> [UInt8] {
        if !protocolReady,let error=compatibilityError {throw error}
        try refreshLightingProfile()
        try requireExpectedLightingProfile(restoreExpectedProfile)
        guard let length = S4.stateLength(firmware, model: model) else {
            throw failure("UNSUPPORTED_FIRMWARE", "暂不支持此固件，请检查 NuPhy Lab 更新。")
        }
        let state = try request(0xd5, length: length)
        guard S4.readableState(state, firmware: firmware, model: model) else {
            protocolReady = false
            diagnostic("Lighting state probe \(model.rawValue) \(S4.firmwareVersion(firmware)): \(state)")
            throw failure("UNSUPPORTED_PROTOCOL", "正在重新连接键盘，请稍候。")
        }
        return state
    }
    private func keyLayer(_ command: UInt8, _ layer: Int) throws -> [Int] {
        var bytes = [UInt8]()
        let layerBytes = model.keymapKeyCount * 2
        while bytes.count < layerBytes {
            bytes += try request(command,length:min(56,layerBytes-bytes.count),address:layer*layerBytes+bytes.count)
        }
        return stride(from:0,to:layerBytes,by:2).map { Int(bytes[$0]) << 8 | Int(bytes[$0+1]) }
    }
    // This operation itself is read-only, including while F4 is leased.
    func readKeymap() throws -> [String: Any] {
        if !protocolReady,let error=compatibilityError {throw error}
        try requireConnected();try identify()
        let geometry = try request(0xa0,length:8)
        guard model.validGeometry(geometry) else { throw failure("KEYMAP_UNSUPPORTED", "此键盘的键位结构尚不支持自动适配。") }
        let defaults = try [keyLayer(0xb1,0),keyLayer(0xb1,4)]
        // Read the live table after the immutable defaults, so recovery cannot
        // commit against a snapshot that predates those extra round trips.
        let active = try keyLayer(0xb2,Int(geometry[0])*4)
        guard try request(0xa0,length:8) == geometry else { throw failure("KEYMAP_CHANGED", "键盘模式已改变，请重新适配。") }
        return ["mode":Int(geometry[0]),"active":active,"defaults":defaults,"locationId":locationId,
                "firmwareVersion":S4.firmwareVersion(firmware),"readOnly":true,
                "geometryVerified":true,"modelId":model.rawValue,"productId":productID,
                "matrixKeyCount":model.matrixKeyCount,"keymapKeyCount":model.keymapKeyCount,
                "protocol":model.protocolName + "-keymap",
                "functionKeyLeaseSupported":model.supportsFunctionKeyAdaptation(firmware) && keyRecovery["blocking"] as? Bool != true,
                "functionKeyLease":hasFunctionKeyBackup && ownsCurrentFunctionKeyLease && keyRecoveryError == nil,
                "unownedFunctionKeyHistory":hasFunctionKeyBackup && !ownsCurrentFunctionKeyLease && !hasLostFunctionKeyRecovery,
                "keyRecovery":keyRecovery]
    }
    private let factoryFunctionValues = [105,106,32262,32263,32264,32278,172,174,171,168,170,169]
    private var isolatesSharedFunctionInputs:Bool { model != .air75 && model != .kick75 && model != .air65 }
    private func validFunctionAssignments(_ saved:FunctionKeyBackup,_ defaults:[[Int]]) -> Bool {
        guard defaults.count == 2, defaults.allSatisfy({$0.count == model.keymapKeyCount}) else {return false}
        return saved.assignments.allSatisfy { item in
            defaults[1].firstIndex(of:item.target) == item.position && defaults[1].lastIndex(of:item.target) == item.position &&
            defaults[0][item.position] == saved.original[item.position] && saved.original[item.position] == factoryFunctionValues[item.target-58]
        }
    }
    private func plannedFunctionAssignments(_ active:[Int],_ defaults:[[Int]],_ keys:[String]) throws -> [FunctionKeyAssignment] {
        var result=[FunctionKeyAssignment]()
        for target in 58...69 where keys.contains("F\(target-57)") {
            guard let position=defaults[1].firstIndex(of:target),defaults[1].lastIndex(of:target)==position,position<model.matrixKeyCount else {
                throw failure("KEYMAP_UNSUPPORTED","无法确认功能键的物理位置。")
            }
            let original=factoryFunctionValues[target-58]
            guard active[position]==original,defaults[0][position]==original else {continue}
            let shared = isolatesSharedFunctionInputs && active.filter{$0==original}.count>1
            if target==61 || shared {result.append(FunctionKeyAssignment(position:position,target:target))}
        }
        return result
    }
    private func loadFunctionKeyBackup() throws -> FunctionKeyBackup {
        let record:FunctionKeyBackup
        do { record = try JSONDecoder().decode(FunctionKeyBackup.self,from:Data(contentsOf:functionKeyBackupURL)) }
        catch { throw failure("KEY_LEASE_BACKUP", "功能键原键位备份无法读取，已保留文件并停止修改。") }
        guard (record.modelId ?? USBKeyboardModel.air75.rawValue) == model.rawValue,
              (record.productID ?? 0x1028) == productID,
              (record.keymapKeyCount ?? 98) == model.keymapKeyCount,
              record.firmware.count == 6,record.locationId > 0,
              record.original.count == model.keymapKeyCount,record.original.allSatisfy({(0...65535).contains($0)}),
              !record.assignments.isEmpty,record.assignments.count<=12,
              record.position==record.assignments[0].position,
              Set(record.assignments.map{$0.position}).count==record.assignments.count,
              Set(record.assignments.map{$0.target}).count==record.assignments.count,
              record.leased == nil || isolatesSharedFunctionInputs,
              record.assignments.allSatisfy({item in (0..<model.matrixKeyCount).contains(item.position) &&
                  (58...69).contains(item.target) && record.original[item.position]==factoryFunctionValues[item.target-58]}) else {
            throw failure("KEY_LEASE_BACKUP", "功能键原键位备份格式无效，已停止修改。")
        }
        return record
    }
    // Migration permits only restoring the proven factory F4 on the reviewed
    // AIRLINK upgrade, after an explicit same-keyboard confirmation. It never
    // rebinds a journal or enables automatic cross-firmware restoration.
    private func isKnownAirFunctionKeyUpgrade(_ saved:FunctionKeyBackup,_ defaults:[[Int]],mode:Int?) -> Bool {
        let serialTransition = saved.serial == "NuPhy Keybord 0720" &&
            serial.range(of:"^[A-F0-9]{12}$",options:.regularExpression) != nil
        return model == .air75 && mode == 0 && !serial.isEmpty && !saved.serial.isEmpty &&
            saved.firmware == [23,0,1,170,6,0] && S4.isAirLinkFirmware(firmware) &&
            serialTransition && saved.assignments == [FunctionKeyAssignment(position:4,target:61)] &&
            defaults.count == 2 && defaults[0] == saved.original && validFunctionAssignments(saved,defaults)
    }
    private func verifyFunctionKeyTransaction(_ saved:FunctionKeyBackup,_ journal:Data,_ generation:UInt64,_ location:Int,recovery:FunctionKeyRecoveryPreview? = nil,expectedMac:[Int]? = nil) throws {
        try requireConnected();try readIdentity()
        var identityOK = saved.serial==serial && saved.firmware==Array(firmware.prefix(6))
        if let recovery {
            let map = try readKeymap()
            let defaults = map["defaults"] as? [[Int]] ?? []
            identityOK = (map["active"] as? [Int]) == (expectedMac ?? recovery.mac) && recovery.saved == saved && recovery.journal == journal && recovery.serial == serial &&
                recovery.generation == connectionGeneration && recovery.location == locationId &&
                recovery.firmware == Array(firmware.prefix(6)) && isKnownAirFunctionKeyUpgrade(saved,defaults,mode:map["mode"] as? Int)
        }
        guard protocolReady,model.supportsFunctionKeyAdaptation(firmware),generation==connectionGeneration,location==locationId,
              ownsCurrentFunctionKeyLease,identityOK,try loadFunctionKeyBackup()==saved,
              try Data(contentsOf:functionKeyBackupURL)==journal else {
            throw failure("KEY_LEASE_CHANGED","连接或原键位记录已改变，已停止修改并保留备份。")
        }
    }
    private func writeFunctionKey(_ position:Int,_ value:Int,expected:Int,saved:FunctionKeyBackup,journal:Data,generation:UInt64,location:Int,recovery:FunctionKeyRecoveryPreview? = nil) throws {
        guard (0..<model.matrixKeyCount).contains(position),((58...69).contains(value) || factoryFunctionValues.contains(value)) else { throw failure("KEY_LEASE_INVALID", "Invalid F4 lease.") }
        // A multi-key transaction can yield to other control clients between
        // writes. Check the actual next slot, never reuse the first snapshot.
        try verifyFunctionKeyTransaction(saved,journal,generation,location,recovery:recovery)
        // The final slot read follows all metadata/default-table probes. Never
        // leave more round trips between this precondition and the B3 commit.
        let current=try request(0xb2,length:2,address:position*2)
        guard current == [UInt8(expected>>8),UInt8(expected&255)] else {
            throw failure("KEY_LEASE_CHANGED","功能键已被重新配置，已停止修改并保留新配置。")
        }
        let bytes=[UInt8(value >> 8),UInt8(value & 255)]
        _ = try request(0xb3,length:2,address:position*2,payload:bytes)
        // The ACK can precede the keymap commit. Read again, never blind-retry a write.
        for attempt in 0..<5 {
            if attempt > 0 {pump(0.04)}
            let read = try request(0xb2,length:2,address:position*2)
            if read == bytes {return}
        }
        throw failure("KEY_LEASE_VERIFY", "F4 配置未通过回读检查，原键位备份已保留。")
    }
    // The parent JSON request waits 12 seconds. One native key operation has
    // eight seconds total, including reads and rollback; nested calls cannot
    // renew it. Expiry retains recovery data and prevents any later USB frame.
    private func withFunctionKeyBudget<T>(_ operation:()throws->T) throws -> T {
        let previous=functionKeyDeadline
        if previous == nil {functionKeyDeadline=transactionUptime+8}
        defer {functionKeyDeadline=previous}
        return try operation()
    }
    func prepareFunctionKey(_ keys:[String] = ["F4"]) throws -> [String:Any] {
        guard !keys.isEmpty,keys.allSatisfy({ key in (1...12).contains(where:{key=="F\($0)"}) }) else {throw failure("KEY_LEASE_INVALID","Invalid function keys")}
        do {return try withFunctionKeyBudget {try performFunctionKeyPreparation(keys)}}
        catch {
            if hasFunctionKeyBackup || functionKeyMutationAttempted {keyRecoveryError=(error as? BridgeError) ?? failure("KEY_RECOVERY_REQUIRED",error.localizedDescription)}
            throw error
        }
    }
    private func performFunctionKeyPreparation(_ keys:[String]) throws -> [String:Any] {
        if historicalAirFunctionKey != nil && !hasFunctionKeyBackup {
            throw failure("KEY_LEASE_BACKUP", "旧版功能键恢复记录已改变，请重新连接键盘。")
        }
        let map = try readKeymap()
        guard let mode=map["mode"] as? Int,let active=map["active"] as? [Int],let defaults=map["defaults"] as? [[Int]] else {
            throw failure("KEYMAP_UNSUPPORTED", "无法确认功能键的物理位置。")
        }
        if hasFunctionKeyBackup {
            guard ownsCurrentFunctionKeyLease else {
                let error=failure("KEY_LEASE_CONFIRMATION_REQUIRED","检测到上次功能键适配记录，请先确认当前仍是原键盘并恢复。")
                keyRecoveryError=error;throw error
            }
            let saved = try loadFunctionKeyBackup()
            var expected=saved.original
            for item in saved.assignments {expected[item.position]=item.target}
            guard mode==0,saved.serial==serial,saved.locationId==locationId,
                  saved.firmware==Array(firmware.prefix(6)),validFunctionAssignments(saved,defaults),active==expected else {
                throw failure("KEY_LEASE_CHANGED", "键盘配置已改变，请关闭模式并恢复原键位后重试。")
            }
            let next=try plannedFunctionAssignments(saved.original,defaults,keys)
            if next != saved.assignments {
                _ = try restoreFunctionKey()
                return try performFunctionKeyPreparation(keys)
            }
            functionKeyMutationAttempted=true;functionKeyOwnerConnection=connectionGeneration;keyRecoveryError=nil
            return ["leased":true,"verified":true,"keys":saved.assignments.map{"F\($0.target-57)"}]
        }
        guard mode==0 else {return ["leased":false,"verified":true,"keys":[]]}
        let assignments=try plannedFunctionAssignments(active,defaults,keys)
        guard let first=assignments.first else {return ["leased":false,"verified":true,"keys":[]]}
        guard protocolReady,model.supportsFunctionKeyAdaptation(firmware),locationId>0 else { throw failure("KEYMAP_UNSUPPORTED", "键盘未通过功能键兼容检查。") }
        let record=FunctionKeyBackup(firmware:Array(firmware.prefix(6)),serial:serial,locationId:locationId,position:first.position,original:active,
                                     modelId:model.rawValue,productID:productID,keymapKeyCount:model.keymapKeyCount,leased:isolatesSharedFunctionInputs ? assignments : nil)
        try FileManager.default.createDirectory(at:functionKeyBackupURL.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        try JSONEncoder().encode(record).write(to:functionKeyBackupURL,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:functionKeyBackupURL.path)
        let journalHandle = try FileHandle(forWritingTo:functionKeyBackupURL)
        do { try journalHandle.synchronize(); try journalHandle.close() } catch { try? journalHandle.close(); throw error }
        guard try loadFunctionKeyBackup() == record else { throw failure("KEY_LEASE_BACKUP","功能键原键位备份未通过落盘校验，未修改键位。") }
        functionKeyMutationAttempted=true; functionKeyOwnerConnection=connectionGeneration; keyRecoveryError=nil
        let journal=try Data(contentsOf:functionKeyBackupURL),generation=connectionGeneration,location=locationId
        do {
            var expected=active
            for item in assignments {
                guard try keyLayer(0xb2,0)==expected else {throw failure("KEY_LEASE_CHANGED","键盘配置已改变，已停止接管并保留新配置。")}
                try writeFunctionKey(item.position,item.target,expected:expected[item.position],saved:record,journal:journal,generation:generation,location:location)
                expected[item.position]=item.target
            }
            try verifyFunctionKeyTransaction(record,journal,generation,location)
            guard try keyLayer(0xb2,0)==expected else {throw failure("KEY_LEASE_VERIFY","功能键适配未通过完整键位回读。")}
        } catch { _ = try? restoreFunctionKey();throw error }
        return ["leased":true,"verified":true,"keys":assignments.map{"F\($0.target-57)"}]
    }
    func restoreFunctionKey() throws -> [String:Any] {
        do {return try withFunctionKeyBudget {try performAutomaticFunctionKeyRestore()}}
        catch {
            keyRecoveryError=(error as? BridgeError) ?? failure("KEY_RECOVERY_REQUIRED",error.localizedDescription)
            throw error
        }
    }
    private func performAutomaticFunctionKeyRestore() throws -> [String:Any] {
        if connected && !canReadAttachedScope { throw compatibilityError ?? failure("BACKUP_SCOPE_UNCERTAIN", "尚未确认当前键盘的恢复记录。") }
        guard hasFunctionKeyBackup else {
            guard !functionKeyMutationAttempted else {
                throw failure("KEY_LEASE_BACKUP","本轮 功能键临时键位的原备份缺失，无法确认恢复；已停止后续修改。")
            }
            return ["restored":true]
        }
        guard connected else {return ["restored":false,"deferred":true]}
        guard ownsCurrentFunctionKeyLease else {
            let error=failure("KEY_LEASE_CONFIRMATION_REQUIRED","检测到上次功能键适配记录或 USB 接口已改变，请确认同一把键盘后恢复。")
            keyRecoveryError=error;throw error
        }
        guard protocolReady else {throw compatibilityError ?? failure("UNSUPPORTED_PROTOCOL","键盘兼容性尚未确认，功能键原键位备份已保留，未修改键位。")}
        let saved=try loadFunctionKeyBackup(),map=try readKeymap()
        guard let defaults=map["defaults"] as? [[Int]],validFunctionAssignments(saved,defaults),
              saved.serial==serial,saved.locationId==locationId else {
            throw failure("KEY_LEASE_DEVICE", "请将原键盘接回原 USB 接口以恢复功能键。备份已保留。")
        }
        let current = try keyLayer(0xb2,0),positions=Set(saved.assignments.map{$0.position})
        guard saved.firmware==Array(firmware.prefix(6)),current.indices.allSatisfy({positions.contains($0) || current[$0]==saved.original[$0]}) else {
            throw failure("KEY_LEASE_CHANGED", "键盘配置已改变，原键位备份已保留，未覆盖新配置。")
        }
        let journal=try Data(contentsOf:functionKeyBackupURL),generation=connectionGeneration,location=locationId
        var expected=current,external=false
        for item in saved.assignments {
            let latest=try keyLayer(0xb2,0)
            try verifyFunctionKeyTransaction(saved,journal,generation,location)
            guard latest.count==saved.original.count,latest.indices.allSatisfy({positions.contains($0) || latest[$0]==saved.original[$0]}) else {
                throw failure("KEY_LEASE_CHANGED","键盘配置已改变，原键位备份已保留，未覆盖新配置。")
            }
            expected=latest
            external = external || saved.assignments.contains {latest[$0.position] != $0.target && latest[$0.position] != saved.original[$0.position]}
            if latest[item.position]==item.target {
                try writeFunctionKey(item.position,saved.original[item.position],expected:item.target,saved:saved,journal:journal,generation:generation,location:location)
                expected[item.position]=saved.original[item.position]
            }
        }
        try verifyFunctionKeyTransaction(saved,journal,generation,location)
        guard try keyLayer(0xb2,0)==expected else {throw failure("KEY_LEASE_VERIFY","功能键恢复未通过完整键位回读。")}
        if external {
            // Preserve explicit edits while restoring all other owned positions.
            let dir=functionKeyBackupURL.deletingLastPathComponent().appendingPathComponent("key-recovery-history")
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            try FileManager.default.moveItem(at:functionKeyBackupURL,to:dir.appendingPathComponent("function-key-\(UUID().uuidString).json"))
        } else {try FileManager.default.removeItem(at:functionKeyBackupURL)}
        functionKeyMutationAttempted=false;functionKeyOwnerConnection=nil;keyRecoveryError=nil;functionKeyRecoveryPreview=nil
        return ["restored":true,"verified":true,"externalChangePreserved":external]
    }
    private var currentFunctionKeyRecoveryIdentity:[String:Any] {
        ["model":model.name,"firmware":S4.firmwareVersion(firmware),"port":locationId]
    }
    private func archiveObservedOriginalFunctionKeyHistory() throws -> Bool {
        guard connected,protocolReady,hasFunctionKeyBackup,!ownsCurrentFunctionKeyLease,!hasLostFunctionKeyRecovery,
              model != .air75 || Air75JournalScope.trusted(serial) else {return false}
        let data=try Data(contentsOf:functionKeyBackupURL),saved=try loadFunctionKeyBackup()
        let map=try readKeymap(),mac=try keyLayer(0xb2,0)
        let defaults=map["defaults"] as? [[Int]] ?? []
        guard protocolReady,model.supportsFunctionKeyAdaptation(firmware),saved.serial==serial,
              saved.firmware==Array(firmware.prefix(6)),defaults.count==2,
              defaults[0].count==model.keymapKeyCount,defaults[1].count==model.keymapKeyCount,
              validFunctionAssignments(saved,defaults),mac==saved.original,
              try Data(contentsOf:functionKeyBackupURL)==data else {return false}
        let directory=functionKeyBackupURL.deletingLastPathComponent().appendingPathComponent("key-recovery-history")
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let archive=directory.appendingPathComponent("function-key-observed-original-\(UUID().uuidString).json")
        // A generic USB identifier cannot establish the original physical
        // keyboard. This audit records only a complete, already-original map
        // observed on the current connection, with zero USB writes.
        let audit:[String:Any]=["action":"archiveObservedOriginal","automaticReadOnlyVerification":true,
                               "physicalIdentityConfirmed":false,"sameKeyboardConfirmed":false,
                               "originalPort":saved.locationId,"currentPort":locationId,"model":model.rawValue,
                               "firmware":S4.firmwareVersion(firmware),"writtenPositions":[],
                               "verifiedKeymapEntries":mac.count,"archive":archive.lastPathComponent,
                               "observedAt":ISO8601DateFormatter().string(from:Date())]
        let auditURL=archive.appendingPathExtension("audit.json")
        try JSONSerialization.data(withJSONObject:audit,options:[.prettyPrinted,.sortedKeys]).write(to:auditURL,options:.withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:auditURL.path)
        let auditHandle=try FileHandle(forWritingTo:auditURL)
        do {try auditHandle.synchronize();try auditHandle.close()} catch {try? auditHandle.close();throw error}
        guard !ownsCurrentFunctionKeyLease,try Data(contentsOf:functionKeyBackupURL)==data else {
            throw failure("KEY_RECOVERY_STALE","连接或恢复记录已改变，请重新检查后确认。")
        }
        try FileManager.default.moveItem(at:functionKeyBackupURL,to:archive)
        guard try Data(contentsOf:archive)==data else {
            try? FileManager.default.moveItem(at:archive,to:functionKeyBackupURL)
            throw failure("KEY_RECOVERY_ARCHIVE","原恢复记录归档校验失败，请保留诊断记录。")
        }
        let handle=try FileHandle(forWritingTo:archive)
        do {try handle.synchronize();try handle.close()} catch {try? handle.close();throw error}
        functionKeyMutationAttempted=false;functionKeyOwnerConnection=nil;keyRecoveryError=nil;functionKeyRecoveryPreview=nil
        return true
    }
    func previewFunctionKeyRecovery() throws -> [String:Any] {
        functionKeyRecoveryPreview=nil
        guard hasFunctionKeyBackup else {
            return ["token":NSNull(),"original":["model":"unknown","firmware":"unknown","port":0],"current":currentFunctionKeyRecoveryIdentity,"checks":[],"canConfirm":false,"action":"restore","alreadyRestored":false,"recovery":keyRecovery]
        }
        try requireConnected()
        guard protocolReady else {throw compatibilityError ?? failure("KEY_RECOVERY_PROTOCOL","请先恢复稳定连接，再检查 F4 恢复记录。")}
        let data=try Data(contentsOf:functionKeyBackupURL)
        let saved:FunctionKeyBackup
        do {saved=try loadFunctionKeyBackup()}
        catch {
            keyRecoveryError=(error as? BridgeError) ?? failure("KEY_LEASE_BACKUP",error.localizedDescription)
            let raw=try? JSONDecoder().decode(FunctionKeyBackup.self,from:data)
            let original:[String:Any]=["model":raw.flatMap{USBKeyboardModel(rawValue:$0.modelId ?? USBKeyboardModel.air75.rawValue)}?.name ?? "unknown",
                                       "firmware":raw.map{S4.firmwareVersion($0.firmware+[0,0])} ?? "unknown","port":raw?.locationId ?? 0]
            return ["token":NSNull(),"original":original,"current":currentFunctionKeyRecoveryIdentity,"checks":[["id":"backup","label":"原恢复记录格式和型号有效","passed":false]],"canConfirm":false,"action":"restore","alreadyRestored":false,"recovery":keyRecovery]
        }
        let map=try readKeymap(),mac=try keyLayer(0xb2,0)
        let defaults=map["defaults"] as? [[Int]] ?? []
        let positionOK=validFunctionAssignments(saved,defaults)
        let upgrade = isKnownAirFunctionKeyUpgrade(saved,defaults,mode:map["mode"] as? Int)
        let firmwareOK=saved.firmware==Array(firmware.prefix(6)) || upgrade
        let serialOK=saved.serial==serial || upgrade
        let positions=Set(saved.assignments.map{$0.position})
        let otherKeysOK=mac.count==saved.original.count && mac.indices.allSatisfy{positions.contains($0) || mac[$0]==saved.original[$0]}
        let valueOK=saved.assignments.allSatisfy{mac.indices.contains($0.position) && [$0.target,saved.original[$0.position]].contains(mac[$0.position])}
        let recordOK=(try Data(contentsOf:functionKeyBackupURL))==data
        let protocolOK=protocolReady && model.supportsFunctionKeyAdaptation(firmware)
        let checks:[[String:Any]]=[
            ["id":"identity","label":"键盘型号、产品及键位结构与原记录一致","passed":true],
            ["id":"firmware","label":upgrade ? "该固件升级后的完整出厂键位已验证" : "当前固件与原记录一致","passed":firmwareOK],
            ["id":"serial","label":upgrade ? "升级后的 USB 标识格式已验证（仍需确认同一把实体键盘）" : "USB 标识与原记录一致（仍需确认同一把实体键盘）","passed":serialOK],
            ["id":"position","label":"临时功能键的位置和原功能已验证","passed":positionOK],
            ["id":"otherKeys","label":"临时功能键以外的全部原键位保持一致","passed":otherKeysOK],
            ["id":"f4Value","label":"当前为已知临时键或原始功能","passed":valueOK],
            ["id":"record","label":"原恢复记录未被更改","passed":recordOK],
            ["id":"protocol","label":"当前协议允许安全恢复功能键","passed":protocolOK],
            ["id":"port","label":"USB 接口与记录相同（换接口时需确认同一把键盘）","passed":saved.locationId==locationId,"required":false]
        ]
        let canConfirm=firmwareOK && serialOK && positionOK && otherKeysOK && valueOK && recordOK && protocolOK
        let alreadyRestored=valueOK && mac==saved.original
        let action=alreadyRestored ? "archiveVerifiedOriginal" : "restore"
        let token=UUID().uuidString
        if canConfirm {
            functionKeyRecoveryPreview=FunctionKeyRecoveryPreview(token:token,journal:data,saved:saved,mac:mac,firmware:Array(firmware.prefix(6)),serial:serial,location:locationId,generation:connectionGeneration,action:action)
            keyRecoveryError=failure("KEY_LEASE_CONFIRMATION_REQUIRED","请确认当前仍是原键盘；恢复操作只会还原临时功能键，其他键位保持不变。")
        } else {keyRecoveryError=failure("KEY_RECOVERY_MISMATCH","当前键盘或配置与原恢复记录不一致，已保留备份，未修改任何键位。")}
        return ["token":canConfirm ? token : NSNull() as Any,
                "original":["model":model.name,"firmware":S4.firmwareVersion(saved.firmware+[0,0]),"port":saved.locationId],
                "current":["model":model.name,"firmware":S4.firmwareVersion(firmware),"port":locationId],
                "checks":checks,"canConfirm":canConfirm,"action":action,"alreadyRestored":alreadyRestored,"recovery":keyRecovery]
    }
    func confirmFunctionKeyRecovery(_ command:[String:Any]) throws -> [String:Any] {
        do {return try withFunctionKeyBudget {try performConfirmedFunctionKeyRecovery(command)}}
        catch {
            if hasFunctionKeyBackup || functionKeyMutationAttempted {keyRecoveryError=(error as? BridgeError) ?? failure("KEY_RECOVERY_REQUIRED",error.localizedDescription)}
            throw error
        }
    }
    private func performConfirmedFunctionKeyRecovery(_ command:[String:Any]) throws -> [String:Any] {
        guard command["sameKeyboard"] as? Bool == true,let token=command["token"] as? String,
              let preview=functionKeyRecoveryPreview,preview.token==token else {
            throw failure("KEY_RECOVERY_CONFIRMATION","请先重新检查，并明确确认当前是原来那把键盘。")
        }
        // A confirmation is consumed before any further reads or mutations.
        functionKeyRecoveryPreview=nil
        try requireConnected()
        guard protocolReady,preview.generation==connectionGeneration,preview.location==locationId,preview.serial==serial,
              try Data(contentsOf:functionKeyBackupURL)==preview.journal else {
            throw failure("KEY_RECOVERY_STALE","连接或恢复记录已改变，请重新检查后确认。")
        }
        let map=try readKeymap(),mac=try keyLayer(0xb2,0)
        let defaults=map["defaults"] as? [[Int]] ?? []
        let saved=try loadFunctionKeyBackup()
        let upgrade = isKnownAirFunctionKeyUpgrade(saved,defaults,mode:map["mode"] as? Int)
        guard saved==preview.saved,Array(firmware.prefix(6))==preview.firmware,(saved.firmware==preview.firmware || upgrade),
              mac==preview.mac,validFunctionAssignments(saved,defaults),
              protocolReady,model.supportsFunctionKeyAdaptation(firmware),
              try Data(contentsOf:functionKeyBackupURL)==preview.journal else {
            throw failure("KEY_RECOVERY_STALE","键盘配置已改变，请重新检查后确认。原备份已保留。")
        }
        let shouldWrite=preview.action=="restore"
        var writtenPositions=[Int]()
        if shouldWrite {
            functionKeyMutationAttempted=true;functionKeyOwnerConnection=connectionGeneration
            var expected=mac
            for item in saved.assignments where mac[item.position] == item.target {
                guard try keyLayer(0xb2,0)==expected else {throw failure("KEY_RECOVERY_STALE","键盘配置已改变，请重新检查后确认。原备份已保留。")}
                try writeFunctionKey(item.position,saved.original[item.position],expected:item.target,saved:saved,journal:preview.journal,generation:preview.generation,location:preview.location,recovery:upgrade ? preview : nil)
                expected[item.position]=saved.original[item.position];writtenPositions.append(item.position)
            }
        }
        if shouldWrite {try verifyFunctionKeyTransaction(saved,preview.journal,preview.generation,preview.location,recovery:upgrade ? preview : nil,expectedMac:saved.original)}
        if upgrade {
            // Archive-only recovery also rechecks the live switch and full map;
            // an old cached lighting profile never authorizes a migration.
            try readIdentity()
            let finalMap=try readKeymap()
            guard preview.serial==serial,preview.firmware==Array(firmware.prefix(6)),
                  preview.generation==connectionGeneration,preview.location==locationId,
                  isKnownAirFunctionKeyUpgrade(saved,finalMap["defaults"] as? [[Int]] ?? [],mode:finalMap["mode"] as? Int),
                  finalMap["active"] as? [Int] == saved.original else {
                throw failure("KEY_RECOVERY_STALE","键盘模式或配置已改变，原恢复记录已保留。")
            }
        }
        let restored=try keyLayer(0xb2,0)
        guard restored==saved.original,try Data(contentsOf:functionKeyBackupURL)==preview.journal else {
            keyRecoveryError=failure("KEY_RECOVERY_VERIFY","F4 恢复未通过完整回读，原备份已保留。")
            throw keyRecoveryError!
        }
        functionKeyMutationAttempted=false;functionKeyOwnerConnection=nil
        let directory=functionKeyBackupURL.deletingLastPathComponent().appendingPathComponent("key-recovery-history")
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let archive=directory.appendingPathComponent("function-key-confirmed-\(UUID().uuidString).json")
        let audit:[String:Any]=["action":preview.action,"sameKeyboardConfirmed":true,"originalPort":saved.locationId,
                               "currentPort":locationId,"model":model.rawValue,"firmware":S4.firmwareVersion(firmware),
                               "firmwareUpgrade":upgrade,"originalFirmware":S4.firmwareVersion(saved.firmware+[0,0]),
                               "writtenPositions":writtenPositions,"verifiedKeymapEntries":restored.count,
                               "archive":archive.lastPathComponent,"confirmedAt":ISO8601DateFormatter().string(from:Date())]
        let auditData=try JSONSerialization.data(withJSONObject:audit,options:[.prettyPrinted,.sortedKeys])
        let auditURL=archive.appendingPathExtension("audit.json")
        try auditData.write(to:auditURL,options:.withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:auditURL.path)
        let auditHandle=try FileHandle(forWritingTo:auditURL)
        do {try auditHandle.synchronize();try auditHandle.close()} catch {try? auditHandle.close();throw error}
        // Move the exact original bytes into history only after full readback.
        // Never rewrite its USB location to impersonate a new physical identity.
        try FileManager.default.moveItem(at:functionKeyBackupURL,to:archive)
        guard try Data(contentsOf:archive)==preview.journal else {
            try? FileManager.default.moveItem(at:archive,to:functionKeyBackupURL)
            throw failure("KEY_RECOVERY_ARCHIVE","原恢复记录归档校验失败，请保留诊断记录。")
        }
        let archiveHandle=try FileHandle(forWritingTo:archive)
        do {try archiveHandle.synchronize();try archiveHandle.close()} catch {try? archiveHandle.close();throw error}
        keyRecoveryError=nil
        historicalAirFunctionKey=nil
        return ["restored":true,"verified":true,"archived":true,"writesPerformed":shouldWrite,"keymapEntriesVerified":restored.count,"recovery":keyRecovery]
    }
    func readRGB() throws -> [UInt8] {
        if !protocolReady,let error=compatibilityError {throw error}
        _ = try requireConnected()
        // D8 acknowledgement precedes the firmware's rendered D2 buffer update.
        // Reading immediately can mix 18 old LEDs with the rest of the new frame.
        // Wait only on diagnostic reads; ordinary animation writes stay unblocked.
        if let writtenAt = lastRGBWriteAt {
            let remaining = writtenAt + 0.045 - ProcessInfo.processInfo.systemUptime
            if remaining > 0 { pump(remaining) }
        }
        var bytes = [UInt8]()
        while bytes.count < model.totalCount * 3 {
            let count = min(54, model.totalCount * 3 - bytes.count)
            bytes += try request(0xd2, length: count, address: bytes.count)
            if bytes.count < model.totalCount * 3 { pump(0.008) }
        }
        return bytes
    }
    private func loadBackup() throws -> LightingBackup {
        let record = try journals.read(backupURL, serial: serial)
        guard (record.lightingProfile ?? 0) == lightingProfile else {
            throw failure("INVALID_BACKUP", "The lighting backup does not belong to this profile.")
        }
        return record
    }
    private func ensureBackup(requirePerKey: Bool = true, sideOnly: Bool = false, expectedProfile: UInt8? = nil) throws {
        _ = try requireConnected()
        if protocolReady { try refreshVerifiedIdentity() }
        if requirePerKey, model.globalPalette, !model.usesAirLinkPalette(firmware), !deferredProfiles.isEmpty {
            // Legacy Kick and NODE share a D8 palette across both profiles.
            // Do not create a second profile's baseline from a leased palette.
            throw failure("RECOVERY_REQUIRED", "请先切回原 Mac/Win 档位恢复灯效，再控制另一档位。")
        }
        if !sideOnly, backup?.sideOnly == true {
            // Release the side lease before acquiring the main zone. Capture
            // the user's current main settings, not the older side snapshot.
            _ = try restoreSide()
        }
        if mutationAttempted, let retained=backup {
            if !sideOnly && retained.schema != 3 {try S4.requireRestorableMainColor(retained.state,firmware:firmware,model:model,original:true)}
            return
        }
        guard !recoveryPending else {
            throw failure("RECOVERY_REQUIRED", "A previous lighting backup exists. Call restore before starting another lighting session.")
        }
        guard protocolReady, !requirePerKey || S4.supportsPerKey(firmware, model: model) else { throw failure("PER_KEY_UNSUPPORTED", "此固件尚不支持逐键灯效；Kick75 请通过 NuPhyIO 更新到 4.0.18.6，原生灯效仍可使用。") }
        let state = try readState()
        try requireExpectedLightingProfile(expectedProfile)
        let verifyAirLinkOriginal = !sideOnly && state[0] != 0 && model.usesAirLinkPalette(firmware) &&
            (state[0] == 21 || !S4.stableAirLinkMainColor(state, firmware: firmware, model: model))
        if !sideOnly && !verifyAirLinkOriginal { try S4.requireRestorableMainColor(state,firmware:firmware,model:model,original:true) }
        let capturedProfile = lightingProfile
        guard state[9] <= 4 else { throw failure("UNSUPPORTED_SIDE_MODE", "The current side mode is outside the five stock modes; no configuration was changed.") }
        if !sideOnly && model == .air75 && state.count == 17 && state[0] == 21 && state[1] != 100 {
            throw failure("CUSTOM_BACKUP_LOSSY", "Another custom renderer is active below 100% brightness. Its original RAM values cannot be recovered exactly; select a stock effect first.")
        }
        let colors = sideOnly ? [UInt8](repeating: 0, count: model.totalCount * 3) : try readRGB()
        if verifyAirLinkOriginal {
            let ownedStateStable = S4.ownedStateMatches(state, try readState(), firmware: firmware, model: model)
            let pixelsStable = state[0] == 21 ? (try readRGB()).prefix(model.keyCount * 3) == colors.prefix(model.keyCount * 3) : true
            if !ownedStateStable || !pixelsStable {
                throw failure("ORIGINAL_LIGHTING_CHANGED", "键盘的原灯效仍在变化，请暂停其他灯效后重试。")
            }
        }
        try refreshLightingProfile()
        try requireExpectedLightingProfile(expectedProfile)
        guard capturedProfile == lightingProfile else {
            throw failure("LIGHTING_PROFILE_CHANGED", "键盘档位已改变，请重新播放灯效。")
        }
        let record = LightingBackup(schema: verifyAirLinkOriginal ? 3 : (sideOnly ? 2 : 1), createdAt: ISO8601DateFormatter().string(from: Date()), productID: productID, serial: serial,
                                    firmware: firmware, state: state, renderedColors: colors, lightingProfile: lightingProfile, sideOnly: sideOnly ? true : nil,
                                    mainOnly: !model.supportsSideControl && !sideOnly ? true : nil)
        do {
            try FileManager.default.createDirectory(at: backupURL.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            // Exclusive creation prevents two bridges from replacing the original.
            let fd = Darwin.open(backupURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, S_IRUSR | S_IWUSR)
            guard fd >= 0 else { throw failure("BACKUP_CREATE_FAILED", "Cannot exclusively create backup; another lighting session may be active.") }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            do {
                let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try handle.write(contentsOf: encoder.encode(record))
                try handle.synchronize()
                try handle.close()
            } catch {
                try? handle.close()
                // A failed backup is retained for review; no device write follows.
                throw error
            }
            backup = record
        } catch let error as BridgeError { throw error }
        catch { throw failure("BACKUP_SAVE_FAILED", "No lighting was changed because the backup could not be saved: \(error.localizedDescription)") }
    }
    private func writeStateVerified(_ state: [UInt8]) throws {
        // For the saved schema-3 color, try raw RGB first. Use a different
        // encoding only after a confirmed HSV-only readback on this keyboard.
        let verifiedOriginalColor = backup?.schema == 3 && backup?.state[6..<9] == state[6..<9]
        if !verifiedOriginalColor { try S4.requireRestorableMainColor(state,firmware:firmware,model:model) }
        try verifyLightingProfileForWrite()
        let expectedProfile = lightingProfile
        let current = try readState()
        try requireOwnedLightingProfile(expectedProfile)
        let plan = try S4.stateWritePlan(state, current: current, firmware: firmware, model: model)
        for segment in plan {
            try requireOwnedLightingProfile(expectedProfile)
            var payload = segment.payload
            if model == .air75 && segment.address == 0 && Array(firmware.prefix(6)) == [23,0,1,170,6,0] {
                payload.replaceSubrange(6..<9, with: try S4.exactMainColorInput(Array(state[6..<9])))
            }
            // Never transmit preset fields; keep main/side RGB triplets intact.
            let echo = try request(0xd6, length: payload.count, address: segment.address, payload: payload)
            guard echo == payload else { throw failure("STATE_ACK_MISMATCH", "D6 did not echo the complete lighting payload.") }
            pump(0.12)
        }
        var lastRead = [UInt8]()
        for attempt in 0..<5 {
            lastRead = try readState()
            try requireOwnedLightingProfile(expectedProfile)
            if S4.ownedStateMatches(state, lastRead, firmware: firmware, model: model) { return }
            if attempt < 4 { pump(0.12) }
        }
        if verifiedOriginalColor {
            let rgb = Array(state[6..<9])
            var quantized = state
            quantized.replaceSubrange(6..<9, with: S4.mainColorReadback(rgb))
            if quantized != state, S4.ownedStateMatches(quantized, lastRead, firmware: firmware, model: model) {
                let encoded = try S4.exactMainColorInput(rgb)
                try writeOriginalSegment(address: 6, payload: encoded, profile: expectedProfile)
                lastRead = try readState()
                try requireOwnedLightingProfile(expectedProfile)
                if S4.ownedStateMatches(state, lastRead, firmware: firmware, model: model) { return }
            }
        }
        diagnostic("D6 verify expected=\(state) actual=\(lastRead)")
        throw failure(S4.stateMismatchCode(expected: state, observed: lastRead), "D5 mismatch: expected \(state), observed \(lastRead).")
    }
    private func writeOriginalSegment(address: Int, payload: [UInt8], profile: UInt8) throws {
        try verifyLightingProfileForWrite()
        try requireOwnedLightingProfile(profile)
        guard try request(0xd6, length: payload.count, address: address, payload: payload) == payload else {
            throw failure("STATE_ACK_MISMATCH", "The keyboard did not acknowledge the original lighting setting.")
        }
        pump(0.12)
    }
    private func originalLightingMatches(_ saved: LightingBackup) throws -> Bool {
        let state = try readState()
        try requireOwnedLightingProfile(saved.lightingProfile ?? 0)
        guard S4.ownedStateMatches(saved.state, state, firmware: firmware, model: model) else { return false }
        guard saved.state[0] == 21 else { return true }
        let rgb = try readRGB()
        try refreshLightingProfile()
        try requireOwnedLightingProfile(saved.lightingProfile ?? 0)
        return rgb.prefix(model.keyCount * 3) == saved.renderedColors.prefix(model.keyCount * 3)
    }
    // Changing D6 mode loads the existing table without replacing it. Prove
    // reversibility with that table still on the device, before permitting D8.
    @discardableResult
    private func restoreAirLinkSettings(_ saved: LightingBackup) throws -> Bool {
        if saved.brightnessLast == nil, try originalLightingMatches(saved) { return false }
        let profile = saved.lightingProfile ?? 0
        try writeStateVerified(saved.state)
        if saved.brightnessLast != true, try originalLightingMatches(saved) { return false }
        if saved.state[0] == 21 && saved.brightnessLast != false {
            try writeOriginalSegment(address: 1, payload: [saved.state[1]], profile: profile)
            if try originalLightingMatches(saved) { return true }
        }
        if saved.state[0] == 21, let captured = saved.customColors, try matchAirLinkDimmedPixels(saved, captured: captured) {
            return saved.brightnessLast == true
        }
        throw failure("RESTORE_COLOR_MISMATCH", "键盘返回的灯光与原设置不一致，原始恢复记录已保留。")
    }
    // A dimmed pixel can distinguish two D8 values which D2 rounds to the
    // same full-bright byte. Correct only those pixels, within that interval.
    private func matchAirLinkDimmedPixels(_ saved: LightingBackup, captured: [UInt8]) throws -> Bool {
        let full = S4.renderedCustomColors(captured, firmware: firmware, model: model)
        let low = try S4.paletteFromRendered(full, firmware: firmware, model: model)
        let high = try S4.paletteFromRendered(full, firmware: firmware, high: true, model: model)
        let maxSteps = captured.indices.map { Int(high[$0]) - Int(low[$0]) }.max() ?? 0
        var palette = captured
        for _ in 0..<maxSteps {
            let state = try readState()
            try requireOwnedLightingProfile(saved.lightingProfile ?? 0)
            guard S4.ownedStateMatches(saved.state, state, firmware: firmware, model: model) else { return false }
            let actual = try readRGB()
            var next = palette
            for i in palette.indices where actual[i] != saved.renderedColors[i] {
                if actual[i] < saved.renderedColors[i], palette[i] < high[i] { next[i] += 1 }
                else if actual[i] > saved.renderedColors[i], palette[i] > low[i] { next[i] -= 1 }
                else { return false }
            }
            if palette == next { return true }
            try writeRGB(next, previous: palette)
            palette = next
            pump(1.15)
        }
        return try originalLightingMatches(saved)
    }
    private func capturePaletteForSession(_ working: [UInt8]) throws {
        try writeStateVerified(working)
        guard let saved = backup, saved.customColors == nil, working.count == 22 || model.globalPalette else { return }
        let full = Array(try readRGB().prefix(model.keyCount * 3))
        let colors: [UInt8]
        var brightnessLast: Bool?
        if saved.schema == 3 {
            brightnessLast = try restoreAirLinkSettings(saved)
            if saved.state[0] == 21 {
                colors = try S4.airLinkPalette(full: full, original: Array(saved.renderedColors.prefix(model.keyCount * 3)), state: saved.state, firmware: firmware, brightnessLast: brightnessLast == true, model: model)
            } else { colors = try S4.paletteFromRendered(full, firmware: firmware, model: model) }
        } else { colors = try S4.paletteFromRendered(full, firmware: firmware, model: model) }
        try verifyLightingProfileForWrite()
        backup = try journals.saveCustomColors(colors, record: saved, serial: serial, brightnessLast: brightnessLast)
        if saved.schema == 3 { try writeStateVerified(working) }
    }
    private func sideStateMatches(_ expected: [UInt8], _ observed: [UInt8]) -> Bool {
        guard expected.count == observed.count, observed.count >= 17 else { return false }
        var target = observed
        target.replaceSubrange(9..<17, with: expected[9..<17])
        return S4.statesMatch(target, observed, firmware: firmware, model: model)
    }
    private func requireExpectedLightingProfile(_ expected: UInt8?) throws {
        if let expected = expected, expected != lightingProfile {
            throw failure("LIGHTING_PROFILE_CHANGED", "Keyboard profile changed since the caller's observation; lighting output was not applied.")
        }
    }
    private func mergedExpectedLightingProfile(_ expected: UInt8?) throws -> UInt8? {
        if let outer = restoreExpectedProfile, let inner = expected, outer != inner {
            throw failure("LIGHTING_PROFILE_CHANGED", "Nested lighting recovery cannot change the original operation's profile.")
        }
        return expected ?? restoreExpectedProfile
    }
    private func withExpectedLightingProfile<T>(_ expected: UInt8?, _ action: () throws -> T) throws -> T {
        let expected = try mergedExpectedLightingProfile(expected)
        if expected != nil {
            try requireConnected(); try refreshLightingProfile(); try requireExpectedLightingProfile(expected)
        }
        let prior = restoreExpectedProfile
        restoreExpectedProfile = expected ?? prior
        defer { restoreExpectedProfile = prior }
        return try action()
    }
    private func writeSideStateVerified(_ state: [UInt8], expectedProfile: UInt8? = nil) throws {
        try verifyLightingProfileForWrite()
        try requireExpectedLightingProfile(expectedProfile)
        let profile = lightingProfile
        let payload = Array(state[9..<17])
        try requireOwnedLightingProfile(profile)
        // D6 supports an addressed side segment. Do not resend main fields even
        // with their last read values: Fn adjustments can occur between reads.
        let echo = try request(0xd6, length: payload.count, address: 9, payload: payload)
        guard echo == payload else { throw failure("STATE_ACK_MISMATCH", "D6 did not echo the side payload.") }
        for attempt in 0..<5 {
            pump(0.12)
            let observed = try readState()
            try requireOwnedLightingProfile(profile)
            if sideStateMatches(state, observed) { return }
            if attempt == 4 { throw failure("RESTORE_STATE_MISMATCH", "Side state did not verify; backup retained.") }
        }
    }
    private func finishSideLease(_ saved: LightingBackup) throws {
        guard saved.sideOnly == true else { return }
        guard !armed, try loadBackup() == saved else {
            throw failure("INVALID_BACKUP", "The side recovery record changed; retained for review.")
        }
        do { try FileManager.default.removeItem(at: backupURL) }
        catch { throw failure("BACKUP_CLEANUP_FAILED", "Verified side restoration could not remove its journal.") }
        backup = nil; mutationAttempted = false
    }
    private func requireOwnedLightingProfile(_ expected: UInt8) throws {
        // readState() performs another A0 and may discover a physical switch
        // after the first write check. Never address that newly selected profile
        // with a different profile's original journal, or accept its readback.
        guard lightingProfile == expected, let saved = backup,
              (saved.lightingProfile ?? 0) == expected else {
            throw failure("LIGHTING_PROFILE_CHANGED", "Keyboard profile changed before a verified lighting write; original journal retained.")
        }
    }
    private func withSleepArmFailureCleanup(_ action: () throws -> [String:Any]) throws -> [String:Any] {
        do { return try action() }
        catch {
            let original = error
            // A durable sleep lease can precede even RGB preflight. Keep this
            // outside the existing RGB rollback scope so malformed lighting
            // originals, profile changes and identity failures also hand it back.
            if boardSleepLeasePending {
                do { _ = try releaseBoardSleepLease() }
                catch { throw failure("SLEEP_RESTORE_REQUIRED", "Lighting preparation failed: \(original). Board sleep restoration also failed: \(error). Its original record is retained.") }
            }
            throw original
        }
    }
    func arm() throws -> [String: Any] {
        try withSleepArmFailureCleanup { try armWithLightingBackup() }
    }
    private func armWithLightingBackup() throws -> [String: Any] {
        guard S4.supportsPerKey(firmware, model: model) else { throw failure("PER_KEY_UNSUPPORTED", "此固件尚不支持逐键灯效；Kick75 请通过 NuPhyIO 更新到 4.0.18.6，原生灯效仍可使用。") }
        if armed { return ["armed": true, "backupPath": backupURL.path, "alreadyArmed": true] }
        try ensureBackup()
        var next = try readState()
        next[0] = 21; next[1] = 100; next[4] = 1
        // New firmware renders the stored palette through the main colour's
        // value as well as brightness. Use white while owning per-key output.
        if next.count == 22 { next.replaceSubrange(6..<9, with: [255,255,255]) }
        mutationAttempted = true
        do {
            try capturePaletteForSession(next)
            armed = true; firstPaintVerified = false; lastPaint = nil
            return ["armed": true, "state": next, "backupPath": backupURL.path, "verified": true]
        } catch { throw rollbackError(error) }
    }
    func armConnectionWake(expectedProfile: UInt8? = nil) throws -> [String: Any] {
        try withSleepArmFailureCleanup {
            try withExpectedLightingProfile(expectedProfile) { try prepareConnectionWake() }
        }
    }
    private func prepareConnectionWake() throws -> [String: Any] {
        try requireConnected()
        guard supportsConnectionWake else {
            throw failure("CONNECTION_WAKE_UNSUPPORTED", "This keyboard has no verified connection-wake preparation path.")
        }
        try identify()
        guard supportsConnectionWake, !hasLostFunctionKeyRecovery else {
            throw failure("CONNECTION_WAKE_UNSUPPORTED", "Keyboard identity or recovery changed before connection-wake preparation.")
        }
        var current = try readState()
        if let live = backup, (live.lightingProfile ?? 0) != lightingProfile {
            throw failure("LIGHTING_PROFILE_CHANGED", "Keyboard profile changed; the original recovery record is retained.")
        }
        try journals.migrateLegacy(serial: serial)
        var retainedOriginal = recoveryPending
        if retainedOriginal {
            let durable = try loadBackup()
            guard backup == nil || backup == durable,
                  Array(durable.firmware.prefix(6)) == Array(firmware.prefix(6)) else {
                throw failure("INVALID_BACKUP", "The original connection-wake recovery record changed or belongs to another firmware.")
            }
            backup = durable
            if durable.sideOnly == true {
                _ = try restoreSide()
                current = try readState()
                retainedOriginal = false
            }
            // Empty serials use the existing verified restoration path. They do
            // not establish the physical identity needed for quiet continuation.
            if retainedOriginal && (serial.isEmpty || durable.serial.isEmpty) {
                _ = try restore(expectedProfile:durable.lightingProfile ?? 0)
                current = try readState()
                retainedOriginal = false
            } else if durable.serial != serial {
                throw failure("BACKUP_DEVICE_MISMATCH", "The pending connection-wake record belongs to another keyboard.")
            }
        }
        if !retainedOriginal { try ensureBackup() }
        guard let original = backup, try loadBackup() == original else {
            throw failure("INVALID_BACKUP", "The original connection-wake backup is not durably verified.")
        }
        if original.schema != 3 { try S4.requireRestorableMainColor(original.state,firmware:firmware,model:model,original:true) }
        let quietPreparation = retainedOriginal && original.customColors != nil
        var presetArchive: URL?
        if S4.presetFieldsDiffer(original.state, current, firmware: firmware, model: model) {
            presetArchive = try journals.preservePresetHistory(original, serial: serial)
        }
        var ready = current
        ready[0] = 21; ready[1] = 100; ready[4] = 1
        ready.replaceSubrange(6..<9, with: [255,255,255])
        if model.supportsSideControl {
            ready[9] = 2; ready[10] = 0; ready[12] = 0; ready[13] = 0
            ready.replaceSubrange(14..<17, with: [0,0,0])
        }
        let black = [UInt8](repeating: 0, count: model.keyCount * 3)
        armed = false; firstPaintVerified = false; lastPaint = nil
        mutationAttempted = true
        do {
            if quietPreparation {
                // Verified 1.0.23.6 has no independent brightness gate: D6
                // brightness writes HSV V, and a later RGB-white field resets
                // V to 200. D2 and the LED driver share that rendered buffer.
                // Only an already durable complete palette lets us enter dark,
                // overwrite the live table, then enable white without exposing
                // the old table. Re-selecting 21 does not reload a same-profile
                // D8 table (official binary cd5c/cdb0/148fc; see QA evidence).
                var dark = ready
                dark[1] = 0; dark.replaceSubrange(6..<9, with: [0,0,0])
                try writeStateVerified(dark)
            } else {
                // A fresh/state-only original must capture its persistent
                // palette before D8. This necessarily exposes that main table;
                // mute side lights in the same D6 and minimize the native gap.
                try capturePaletteForSession(ready)
            }
            try writeRGB(black)
            if quietPreparation { try writeStateVerified(ready) }
            let verificationStarted = ProcessInfo.processInfo.systemUptime
            var rendered = try readRGB()
            var observed = try readState()
            try requireOwnedLightingProfile(original.lightingProfile ?? 0)
            func nonblackKeys(_ pixels: [UInt8]) -> [Int] {
                (0..<model.keyCount).filter { index in
                    pixels[(index * 3)..<(index * 3 + 3)].contains(where: { $0 != 0 })
                }
            }
            func reportBlackout(_ stage: String, _ pixels: [UInt8], _ state: [UInt8]) -> Bool {
                let colors = hexColors(pixels)
                let nonblack = colors.indices.filter { colors[$0] != "#000000" }
                let main = nonblack.filter { $0 < model.keyCount }
                let side = nonblack.filter { $0 >= model.keyCount }
                let evidence = nonblack.map { "\($0):\(colors[$0])" }.joined(separator: ",")
                let elapsed = Int((ProcessInfo.processInfo.systemUptime - verificationStarted) * 1000)
                diagnostic("Connection-wake blackout stage=\(stage) transition=\(retainedOriginal ? "retainedOriginal" : "capturedOriginal") quietPreparation=\(quietPreparation) profile=\(lightingProfile) elapsedMs=\(elapsed) mainNonblack=\(main.count) sideNonblack=\(side.count) nonblackLEDs=[\(evidence)] state=\(state)")
                return !side.isEmpty
            }
            var sideIndicatorObserved = reportBlackout("initial", rendered, observed)
            // D5 proves configuration, not that the asynchronous rendered D2
            // buffer has caught up after D6. Retry reads only, never an uncertain
            // write, with at most two bounded settling observations.
            let firstObservedAt = ProcessInfo.processInfo.systemUptime
            for delay in [0.05, 0.12] where !nonblackKeys(rendered).isEmpty {
                let remaining = firstObservedAt + delay - ProcessInfo.processInfo.systemUptime
                if remaining > 0 { pump(remaining) }
                rendered = try readRGB()
                observed = try readState()
                try requireOwnedLightingProfile(original.lightingProfile ?? 0)
                sideIndicatorObserved = reportBlackout("settle\(Int(delay * 1000))ms", rendered, observed) || sideIndicatorObserved
            }
            guard nonblackKeys(rendered).isEmpty else {
                throw failure("COLOR_VERIFY_FAILED", "Connection-wake preparation did not verify all \(model.keyCount) main key slots black; diagnostic pixel evidence was retained.")
            }
            guard S4.ownedStateMatches(ready, observed, firmware: firmware, model: model),
                  let durable = backup, try loadBackup() == durable else {
                throw failure("INVALID_BACKUP", "Connection-wake state or its original backup changed before verification.")
            }
            if S4.presetFieldsDiffer(durable.state, observed, firmware: firmware, model: model), presetArchive == nil {
                presetArchive = try journals.preservePresetHistory(durable, serial: serial)
            }
            armed = true; firstPaintVerified = true; lastPaint = black
            return ["armed":true,"verified":true,"state":observed,"backupPath":backupURL.path,
                    "needsRestore":true,"recoveryPending":true,"unsafeWritesNeeded":true,
                    "transition":retainedOriginal ? "retainedOriginal" : "capturedOriginal",
                    "darkBeforeCapture":quietPreparation,"quietPreparation":quietPreparation,"sideMuted":model.supportsSideControl,
                    // sideMuted describes the verified stock-zone setting.
                    // Firmware-owned side indications may override its pixels;
                    // they do not invalidate a verified black main-key frame.
                    "mainBlackVerified":true,"sideIndicatorObserved":sideIndicatorObserved,
                    "allLightsBlack":rendered.allSatisfy({ $0 == 0 }),
                    "presetHistoryPath":presetArchive?.path ?? ""]
        } catch { throw rollbackError(error) }
    }
    private func writeRGB(_ colors: [UInt8], previous: [UInt8]? = nil) throws {
        try verifyLightingProfileForWrite()
        if let saved = backup, saved.schema == 3 && saved.customColors == nil {
            throw failure("RECOVERY_REQUIRED", "The original lighting palette has not been verified.")
        }
        guard colors.count == model.keyCount * 3 else { throw failure("INVALID_COLORS", "Expected RGB data for \(model.keyCount) keys.") }
        // D8 carries independent index/R/G/B records. Keep the proven 13-record
        // packet size, but do not resend 84 LEDs when only task keys change.
        // First paint, explicit verification and restoration always use a full
        // frame; lastPaint advances only after every packet is acknowledged.
        let changed = (0..<model.keyCount).filter { index in
            guard let previous = previous, previous.count == model.keyCount * 3 else { return true }
            return colors[(index*3)..<(index*3+3)] != previous[(index*3)..<(index*3+3)]
        }
        for start in stride(from: 0, to: changed.count, by: 13) {
            let end = min(start + 13, changed.count)
            var records = [UInt8]()
            for index in changed[start..<end] { records += [UInt8(model.rgbWriteIndices[index])] + Array(colors[(index * 3)..<(index * 3 + 3)]) }
            let echoed = try request(0xd8, length: records.count, payload: records)
            guard echoed == records else { throw failure("COLOR_ACK_MISMATCH", "D8 did not echo the complete indexed RGB records.") }
        }
        lastRGBWriteAt = ProcessInfo.processInfo.systemUptime
    }
    func paint(_ colors: [UInt8], verify: Bool) throws -> [String: Any] {
        guard armed else { throw failure("NOT_ARMED", "Call arm before painting the key LEDs.") }
        guard colors.count == model.canvasCount * 3 || colors.count == model.keyCount * 3 else { throw failure("INVALID_COLORS", "Invalid canvas size.") }
        let colors = Array(colors.prefix(model.keyCount * 3))
        if colors == lastPaint && !verify { return ["painted": model.keyCount, "skipped": true, "verification": "unchanged"] }
        do {
            let fullVerification = verify || !firstPaintVerified
            try writeRGB(colors, previous: fullVerification ? nil : lastPaint)
            if fullVerification {
                let rendered = try readRGB()
                let expected = S4.renderedCustomColors(colors, firmware: firmware, model: model)
                guard Array(rendered.prefix(model.keyCount * 3)) == expected else {
                    let mismatches = expected.indices.filter { rendered[$0] != expected[$0] }
                    diagnostic("D2 verify firmware=\(S4.firmwareVersion(firmware)) mismatchedChannels=\(mismatches.count) samples=\(mismatches.prefix(12).map { "\($0):\(expected[$0])->\(rendered[$0])" }.joined(separator: ","))")
                    throw failure("COLOR_VERIFY_FAILED", "D2 did not show the requested key colors; original lighting will be restored.")
                }
                firstPaintVerified = true
            }
            lastPaint = colors
            return ["painted": model.keyCount, "skipped": false, "verification": fullVerification ? "readback" : "validatedAck"]
        } catch { throw rollbackError(error) }
    }
    // Native effects are available on Kick firmware that predates the D8
    // per-key endpoint. This operation never enters custom mode 21.
    func nativeLighting(_ command: [String:Any]) throws -> [String:Any] {
        try requireConnected()
        guard model == .kick75, protocolReady else { throw failure("NATIVE_LIGHTING_UNSUPPORTED", "此键盘不提供 Kick75 原生灯效控制。") }
        var state = try readState()
        let before = state
        // The official SelfDevKeyboardLightMode enumeration exposes 1...20;
        // mode 0/custom and new mode 21 are deliberately outside this API.
        let stockModes: Set<Int> = [1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20]
        if let value = command["mode"] {
            guard let mode = value as? Int, stockModes.contains(mode) else { throw failure("INVALID_LIGHTING","请选择 Kick75 的官方原生灯效。") }
            state[0] = UInt8(mode)
        }
        for (name,offset,range) in [("brightness",1,0...100),("speed",2,0...4),("direction",3,0...3)] {
            if let value = command[name] {
                guard let number = value as? Int, range.contains(number) else { throw failure("INVALID_LIGHTING","原生灯效参数超出允许范围。") }
                state[offset] = UInt8(number)
            }
        }
        if let value = command["color"] {
            guard let color = value as? String else { throw failure("INVALID_COLOR","Expected an RGB colour.") }
            state.replaceSubrange(6..<9,with:try parseColor(color)); state[4] = 0
        }
        if let value = command["rgb"] {
            guard let rgb = value as? Bool else { throw failure("INVALID_LIGHTING","rgb must be a boolean.") }
            state[4] = rgb ? 1 : 0
        }
        guard (1...20).contains(Int(state[0])) else { throw failure("INVALID_LIGHTING","请选择 Kick75 的官方原生灯效。") }
        if state == before { return ["verified":true,"changed":false,"state":state,"armed":false,"needsRestore":recoveryPending,"recoveryPending":recoveryPending] }
        try ensureBackup(requirePerKey:false)
        mutationAttempted = true
        do {
            try writeStateVerified(state)
            armed = false; firstPaintVerified = false; lastPaint = nil
            return ["verified":true,"changed":true,"state":try readState(),"armed":false,"needsRestore":true,"recoveryPending":true,"backupPath":backupURL.path]
        } catch { throw rollbackError(error) }
    }
    func setSide(color: [UInt8], brightness: Int, expectedProfile: UInt8? = nil) throws -> [String: Any] {
        guard model.supportsSideControl else { throw failure("SIDE_LIGHT_UNSUPPORTED", "Air75 V3 ISO 当前固件仅支持键面背光，无法控制侧灯。") }
        guard color.count == 3, (0...100).contains(brightness) else { throw failure("INVALID_SIDE", "side brightness must be an integer from 0 to 100.") }
        let before = try readState()
        try requireExpectedLightingProfile(expectedProfile)
        var state = before
        state[9] = 2; state[10] = UInt8(brightness); state[12] = 0; state[13] = 0
        state.replaceSubrange(14..<17, with: color)
        let observed = try readState()
        try requireExpectedLightingProfile(expectedProfile)
        if sideStateMatches(state, observed) { return ["sideIndependent": false, "changed": false, "verified": true, "state": state] }
        try ensureBackup(requirePerKey: false, sideOnly: true, expectedProfile: expectedProfile)
        try requireExpectedLightingProfile(expectedProfile)
        mutationAttempted = true
        do {
            try writeSideStateVerified(state, expectedProfile: expectedProfile)
            return ["sideIndependent": false, "changed": true, "state": state, "verified": true]
        } catch {
            let original=error
            if (original as? BridgeError)?.code == "LIGHTING_PROFILE_CHANGED" { throw original }
            do {
                if backup?.sideOnly == true { _ = try restoreSide() }
                else { try writeSideStateVerified(before) }
            } catch { throw failure("RESTORE_REQUIRED", "Side write failed: \(original). Side restoration failed: \(error). Original journal retained.") }
            throw failure((original as? BridgeError)?.code ?? "LIGHTING_FAILED", "\(original). Prior side state restored; main lighting unchanged.")
        }
    }
    func restoreSide(expectedProfile: UInt8? = nil) throws -> [String: Any] {
        _ = try requireConnected()
        if expectedProfile != nil { try refreshLightingProfile();try requireExpectedLightingProfile(expectedProfile) }
        guard let saved = backup else { return ["changed": false, "reason": "noBackup", "sideIndependent": false] }
        guard saved.mainOnly != true else {
            return ["changed": false, "restored": false, "verified": true, "reason": "sideUnowned", "sideIndependent": false]
        }
        try verifyLightingProfileForWrite()
        var state = try readState()
        state.replaceSubrange(9..<17, with: saved.state[9..<17])
        let changed = !sideStateMatches(state, try readState())
        if changed {
            mutationAttempted = true
            try writeSideStateVerified(state, expectedProfile: expectedProfile)
        }
        let observed = try readState()
        try requireOwnedLightingProfile(saved.lightingProfile ?? 0)
        guard sideStateMatches(state, observed) else { throw failure("RESTORE_STATE_MISMATCH", "Side restoration did not verify; backup retained.") }
        try finishSideLease(saved)
        return ["changed": changed, "restored": true, "verified": true, "state": observed, "sideIndependent": false, "needsRestore": recoveryPending]
    }
    private func rollbackError(_ original: Error) -> BridgeError {
        if let error = original as? BridgeError, error.code == "LIGHTING_PROFILE_CHANGED" { return error }
        let retainedURL = backup.map { journals.url($0.lightingProfile ?? 0) } ?? backupURL
        do {
            _ = try restore(expectedProfile:backup.map { $0.lightingProfile ?? 0 } ?? lightingProfile)
            return failure((original as? BridgeError)?.code ?? "LIGHTING_FAILED", "\(original). Original lighting was restored and verified.")
        } catch {
            return failure("RESTORE_REQUIRED", "Lighting operation failed: \(original). Restoration also failed: \(error). Backup retained at \(retainedURL.path).")
        }
    }
    func restore(expectedProfile: UInt8? = nil) throws -> [String: Any] {
        let expectedProfile = try mergedExpectedLightingProfile(expectedProfile)
        // Automatic cleanup belongs to the profile originally observed by the
        // worker. Fence before sleep writes, journal selection, and every D6/D8.
        // Explicit recovery without a profile keeps its current-profile meaning.
        if expectedProfile != nil {
            guard connected else { throw failure("DEVICE_NOT_FOUND", "Keyboard is not connected; recovery retained.") }
            try refreshLightingProfile()
            try requireExpectedLightingProfile(expectedProfile)
        }
        let priorExpectedProfile = restoreExpectedProfile
        restoreExpectedProfile = expectedProfile
        defer { restoreExpectedProfile = priorExpectedProfile }
        // Sleep can be the only mutation (for example, a failed RGB arm).
        // Release it even when there is no lighting journal to restore.
        var sleepResult: [String:Any] = [:]
        var sleepFailure: Error?
        do { sleepResult = try releaseBoardSleepLease() }
        catch { sleepFailure = error }
        if !connected, hasPendingBackups { _ = try connect() }
        if connected && !protocolReady {
            throw compatibilityError ?? failure("UNSUPPORTED_PROTOCOL","键盘兼容性尚未确认，恢复备份已保留，未修改键盘设置。")
        }
        else if connected { try identify(); _ = try readState(); try requireExpectedLightingProfile(expectedProfile); try selectRecoveryProfile() }
        guard recoveryPending else {
            if let error = sleepFailure { throw error }
            return ["restored": sleepResult["restored"] as? Bool ?? false, "reason": "noBackupForCurrentProfile", "verified": true, "needsRestore": false, "recoveryPending": false, "lightingProfile":lightingProfile, "deferredProfiles": deferredProfiles,"boardSleepLease":boardSleepLeaseStatus,"sleepRestoration":sleepResult]
        }
        let saved: LightingBackup
        if let current = backup { saved = current } else { saved = try loadBackup(); backup = saved }
        try verifyLightingProfileForWrite()
        guard Array(saved.firmware.prefix(6)) == Array(firmware.prefix(6)) else {
            throw failure("BACKUP_FIRMWARE_MISMATCH", "Firmware changed since the backup. Refusing to restore an unverified configuration.")
        }
        if saved.sideOnly == true {
            let result = try restoreSide(expectedProfile:expectedProfile)
            if let error = sleepFailure { throw error }
            return result.merging(["verification": "ownedSideState", "recoveryPending": recoveryPending, "lightingProfile":lightingProfile,
                                   "deferredProfiles": deferredProfiles, "sleepRestoration": sleepResult]) { _, new in new }
        }
        if saved.schema != 3 { try S4.requireRestorableMainColor(saved.state,firmware:firmware,model:model,original:true) }
        let initialState = try readState()
        var presetArchive: URL?
        if S4.presetFieldsDiffer(saved.state, initialState, firmware: firmware, model: model) {
            // These fields are not leased by NuPhyLab. Preserve the exact old
            // journal durably, then leave the keyboard's current preset alone.
            // An archival failure leaves the active backup and stops all writes.
            presetArchive = try journals.preservePresetHistory(saved, serial: serial)
            diagnostic("Preset fields preserved firmware=\(S4.firmwareVersion(firmware)) saved=\(Array(saved.state.suffix(5))) current=\(Array(initialState.suffix(5))) archive=\(presetArchive!.path)")
        }
        mutationAttempted = true
        if !model.supportsSideControl && saved.mainOnly != true && !sideStateMatches(saved.state, initialState) {
            try writeSideStateVerified(saved.state, expectedProfile: saved.lightingProfile ?? 0)
        }
        if model == .air75 && saved.state.count == 17 && saved.state[0] == 21 {
            guard saved.state[1] == 100 else { throw failure("CUSTOM_BACKUP_LOSSY", "Cannot exactly restore a dimmed custom framebuffer.") }
        }
        let custom = saved.customColors ?? (saved.schema == 1 && saved.state[0] == 21 ? Array(saved.renderedColors.prefix(model.keyCount * 3)) : nil)
        if let colors = custom {
            var current = try readState()
            var fullPalette = current
            fullPalette[0] = 21; fullPalette[1] = 100; fullPalette[4] = 1
            if current.count == 22 { fullPalette.replaceSubrange(6..<9, with: [255,255,255]) }
            if current != fullPalette {
                current = fullPalette
                try writeStateVerified(fullPalette)
            }
            try writeRGB(colors)
            // The inspected new firmware debounces palette persistence for
            // one second. Leave that idle window before completing recovery.
            if current.count == 22 && saved.customColors != nil { pump(1.15) }
            guard Array(try readRGB().prefix(model.keyCount * 3)) == S4.renderedCustomColors(colors, firmware: firmware, model: model) else {
                throw failure("RESTORE_COLOR_MISMATCH", "The original custom palette did not verify. Backup retained.")
            }
        }
        var target = S4.restoreTarget(saved.state)
        let restoresOff = target != saved.state
        if restoresOff, S4.ownedStateMatches(saved.state, try readState(), firmware: firmware, model: model) {
            // A rejected arm may have left the board switched off throughout.
            // No write is needed to restore an already unchanged state.
            target = saved.state
        } else if saved.schema == 3 && !restoresOff {
            try restoreAirLinkSettings(saved)
        } else { try writeStateVerified(target) }
        if restoresOff {
            let rendered = try readRGB()
            guard rendered.allSatisfy({ $0 == 0 }) else {
                throw failure("RESTORE_COLOR_MISMATCH", "The prior off state did not render completely dark. Backup retained.")
            }
        }
        if saved.state[0] == 21 {
            pump(0.04)
            var actual = try readRGB()
            if saved.schema == 1, let captured = saved.customColors, saved.state.count == 22,
               Array(actual.prefix(model.keyCount * 3)) != Array(saved.renderedColors.prefix(model.keyCount * 3)) {
                // D2 is quantized. Try the other end of each identical-output
                // interval only where the original dimmed output needs it.
                let full = S4.renderedCustomColors(captured, firmware: firmware, model: model)
                let upper = try S4.paletteFromRendered(full, firmware: firmware, high: true, model: model)
                var adjusted = captured
                for i in adjusted.indices where actual[i] != saved.renderedColors[i] { adjusted[i] = upper[i] }
                try writeRGB(adjusted); pump(1.15)
                actual = try readRGB()
            }
            guard Array(actual.prefix(model.keyCount * 3)) == Array(saved.renderedColors.prefix(model.keyCount * 3)) else {
                throw failure("RESTORE_COLOR_MISMATCH", "State restored, but the prior custom key colors did not verify. Backup retained.")
            }
        }
        let observed = try readState()
        guard S4.ownedStateMatches(target, observed, firmware: firmware, model: model) else {
            throw failure("RESTORE_STATE_MISMATCH", "Lighting state changed during restoration. Backup retained.")
        }
        if S4.presetFieldsDiffer(saved.state, observed, firmware: firmware, model: model), presetArchive == nil {
            // Includes drift while restoration was in progress. The original
            // remains active until this second durable archive check succeeds.
            presetArchive = try journals.preservePresetHistory(saved, serial: serial)
            diagnostic("Preset fields changed during scoped restore; original preserved at \(presetArchive!.path)")
        }
        // A moving stock effect does not reproduce an old frame. Verify every
        // owned main/side field, plus D2 for original custom/off output. Preset
        // fields were never written and any differing original stays archived.
        try refreshLightingProfile()
        try requireExpectedLightingProfile(expectedProfile)
        try requireOwnedLightingProfile(saved.lightingProfile ?? 0)
        guard try loadBackup() == saved else {
            throw failure("INVALID_BACKUP", "The active backup changed during restoration; retained for review.")
        }
        do { try FileManager.default.removeItem(at: backupURL) }
        catch { throw failure("BACKUP_CLEANUP_FAILED", "Lighting is verified restored, but the backup could not be removed: \(error.localizedDescription)") }
        backup = nil; mutationAttempted = false; armed = false; firstPaintVerified = false; lastPaint = nil; profileRecoveryPending = false
        if let error = sleepFailure { throw error }
        return ["restored": true, "verified": true, "state": observed, "needsRestore": false, "recoveryPending": false, "lightingProfile":lightingProfile, "deferredProfiles": deferredProfiles,
                "boardSleepLease":boardSleepLeaseStatus,"sleepRestoration":sleepResult,
                "verification": restoresOff ? "allLightsOff" : (saved.state[0] == 21 ? "ownedStateAndCustomColors" : "ownedMainAndSideState"),
                "presetParametersPreserved": saved.state.count == 22,
                "presetHistoryPath": presetArchive?.path ?? ""]
    }
    func disconnect() throws -> [String: Any] {
        var restored: [String: Any] = ["restored": false]
        var sleepRestored: [String: Any] = ["restored":false,"verified":true]
        if boardSleepLeasePending {
            do { sleepRestored = try releaseBoardSleepLease() }
            catch { sleepRestored = ["restored":false,"verified":false,"error":String(describing:error)];diagnostic("Board sleep recovery deferred on disconnect: \(error)") }
        }
        if !protocolReady {
            let pending=recoveryPending,keysPending=hasFunctionKeyBackup || hasLostFunctionKeyRecovery,owned=mutationAttempted || ownsFunctionKeyChanges
            let unownedHistory=hasFunctionKeyBackup && !ownsCurrentFunctionKeyLease && !hasLostFunctionKeyRecovery,lost=hasLostFunctionKeyRecovery
            closeTransport()
            return ["connected":false,"identified":false,"firmwareDetectionAvailable":false,"armed":false,"readOnly":true,"protocolReady":false,
                    "restoration":["restored":false,"verified":!owned,"reason":"readOnly","writesPerformed":false],
                    "recoveryPending":pending,"needsRestore":pending,"unsafeWritesNeeded":owned || sleepMutationAttempted,"functionKeyRecoveryPending":keysPending,
                    "boardSleepLease":boardSleepLeaseStatus,"sleepRestoration":sleepRestored,
                    "unownedFunctionKeyHistory":unownedHistory,"historicalRecoveryLost":lost]
        }
        let functionKeyOwned=ownsFunctionKeyChanges
        let unownedHistory=hasFunctionKeyBackup && !ownsCurrentFunctionKeyLease && !hasLostFunctionKeyRecovery
        // A failed restore must not trap the USB handle open. Keep the durable
        // journal and explicitly report deferred restoration after releasing it.
        if recoveryPending {
            let retainedURL = backup.map { journals.url($0.lightingProfile ?? 0) } ?? backupURL
            do { restored = try restore(expectedProfile:backup.map { $0.lightingProfile ?? 0 } ?? lightingProfile) }
            catch { restored = ["restored": false, "verified": false, "error": String(describing: error), "backupPath":retainedURL.path]; diagnostic("Disconnect recovery deferred: \(error)") }
        }
        closeTransport()
        return ["connected": false, "identified": false, "firmwareDetectionAvailable": false,
                "readOnly": true, "protocolReady": false, "armed": false, "restoration": restored,
                "recoveryPending": recoveryPending, "needsRestore": recoveryPending,
                "unsafeWritesNeeded": mutationAttempted || functionKeyOwned || sleepMutationAttempted,
                "boardSleepLease":boardSleepLeaseStatus,"sleepRestoration":sleepRestored,
                "functionKeyRecoveryPending": hasFunctionKeyBackup || hasLostFunctionKeyRecovery,
                "unownedFunctionKeyHistory":unownedHistory,
                "historicalRecoveryLost":hasLostFunctionKeyRecovery]
    }
    func shutdown() -> Bool {
        var ok = true
        if boardSleepLeasePending {
            do {
                if !connected {
                    // A fresh offline helper has no live serial/firmware. That
                    // is not corruption of a valid original from a prior run.
                    // An owned/previously identified session still has to match
                    // its original, and neither branch opens or writes a device.
                    let neverIdentified = serial.isEmpty && firmware.isEmpty &&
                        !sleepMutationAttempted && sleepLeaseOriginal == nil
                    let saved = try neverIdentified ? boardSleepJournal.readRetained() :
                        boardSleepJournal.read(serial:serial,firmware:firmware,productID:productID)
                    if let owned = sleepLeaseOriginal, owned != saved {
                        throw failure("SLEEP_BACKUP_CHANGED", "The owned board sleep original changed; it has been retained.")
                    }
                    emit(["event":"boardSleepRestoreDeferred","reason":"disconnected","deviceIdentityVerified":!neverIdentified,"backupPath":boardSleepJournal.url.path])
                } else {
                    emit(["event":"boardSleepRestoredOnExit","result":try releaseBoardSleepLease()])
                }
            } catch { ok = false;diagnostic("BOARD SLEEP RESTORE REQUIRED: \(error)");emit(["event":"boardSleepRestoreFailed","error":String(describing:error),"backupPath":boardSleepJournal.url.path]) }
        }
        if mutationAttempted {
            let retainedURL = backup.map { journals.url($0.lightingProfile ?? 0) } ?? backupURL
            do {
                if !connected {
                    // USB removal makes restoration impossible. A validated
                    // durable journal is a safe deferred exit, not a restore.
                    let saved = try backup ?? loadBackup()
                    let retainedURL = journals.url(saved.lightingProfile ?? 0)
                    _ = try journals.read(retainedURL, serial: serial)
                    emit(["event": "restoreDeferred", "reason": "disconnected", "backupPath": retainedURL.path])
                } else {
                    let result = try restore(expectedProfile:backup.map { $0.lightingProfile ?? 0 } ?? lightingProfile); emit(["event": "restoredOnExit", "result": result])
                }
            }
            catch { ok = false; diagnostic("RESTORE REQUIRED: \(error)"); emit(["event": "restoreFailed", "error": String(describing: error), "backupPath": retainedURL.path]) }
        }
        closeTransport()
        return ok
    }
}

struct KeyBinding {
    let name: String
    let code: Int
    let flags: CGEventFlags
    let suppress: Bool
}

// A global hold needs real modifier transitions as well as a keyDown/keyUp.
// Codex's native release watcher observes the global event stream; posting an
// up directly to one PID leaves that watcher holding the shortcut forever.
struct ShortcutChord {
    struct Step {
        let code: CGKeyCode
        let type: CGEventType
        let flags: CGEventFlags
    }
    static let modifiers: [(CGEventFlags, CGKeyCode)] = [(.maskControl,59),(.maskShift,56),(.maskAlternate,58),(.maskCommand,55),(.maskSecondaryFn,63)]
    let down: [Step]
    let up: [Step]
    init(code: CGKeyCode, flags: CGEventFlags, modifierOnly: Bool, alreadyHeld: CGEventFlags) {
        var current = alreadyHeld
        var press = [Step](), release = [Step]()
        let owned = Self.modifiers.filter { flags.contains($0.0) && !alreadyHeld.contains($0.0) }
        for (flag,key) in owned {
            current.insert(flag); press.append(Step(code:key,type:.flagsChanged,flags:current))
        }
        if !modifierOnly {
            press.append(Step(code:code,type:.keyDown,flags:current))
            release.append(Step(code:code,type:.keyUp,flags:current))
        }
        for (flag,key) in owned.reversed() {
            current.remove(flag); release.append(Step(code:key,type:.flagsChanged,flags:current))
        }
        down = press; up = release
    }
}
// A handler lookup is a read-only snapshot, not an acknowledgement from that
// application. openAccepted reports macOS acceptance, never the final chat.
struct TaskOpenHandlerSnapshot {
    let available: Bool
    let bundleId: String?
    let version: String?
    let build: String?
    var json: [String: Any] {
        func field(_ value: String?, _ limit: Int) -> Any {
            guard let value = value, !value.isEmpty, value.count <= limit,
                  value.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil else { return NSNull() }
            return value
        }
        return ["available":available,"bundleId":field(bundleId,160),"version":field(version,80),"build":field(build,80)]
    }
}
enum TaskOpenDiagnostics {
    static func deliver(url: URL, threadId: String, diagnosticId: String?,
                        handler: (URL) -> TaskOpenHandlerSnapshot, open: (URL) -> Bool,
                        now: () -> Double, report: ([String: Any]) -> Void) -> Bool {
        guard let diagnosticId = diagnosticId,
              diagnosticId.range(of: "^task-open:[a-f0-9]{32}$", options: .regularExpression) != nil else {
            return open(url)
        }
        let snapshot = handler(url)
        let accepted = open(url)
        report(["event":"taskOpenResult","diagnosticId":diagnosticId,"threadId":threadId,"uri":url.absoluteString,
                "at":now(),"handler":snapshot.json,"osAccepted":accepted])
        return accepted
    }
}

// BEGIN CODEX CONTROLS
import CryptoKit
enum CodexControlAction: String { case toggleFastMode, dictation, approve, decline, sendPrompt
    var momentary:Bool {[.approve,.decline,.sendPrompt].contains(self)}
}
struct CodexControlContext: Equatable {
    let bundleID: String
    let pid: Int32
    let window: Int
}
struct CodexControlNode {
    let role: String
    var title: String? = nil
    var description: String? = nil
    var help: String? = nil
    var enabled = false
    var actions = [String]()
    var children = [Int]()
    var url: URL? = nil
}
struct CodexControlDecision {
    let node: Int
    let state: String
    let expectedState: String?
    let actionable: Bool
    var menu: Int? = nil
}
// This optional opener only opens the model menu. It must never become a
// general shortcut fallback when an exact speed control cannot be identified.
struct CodexModelPickerOpener {
    let keyCode: Int
    let modifiers: [String]
    static func parse(_ raw: Any?) -> CodexModelPickerOpener? {
        guard let raw=raw as? [String:Any],let code=raw["keyCode"] as? Int,
              let modifiers=raw["modifiers"] as? [String],!modifiers.isEmpty,
              Set(modifiers).count == modifiers.count,
              modifiers.allSatisfy({["control","shift","option","command","fn"].contains($0)}) else{return nil}
        let standard=code == 46 && Set(modifiers) == Set(["control","shift"])
        let dedicated=[105,107,113,106,64,79,80,90].contains(code) && modifiers.contains(where:{$0 != "fn"})
        guard standard || dedicated else{return nil}
        return CodexModelPickerOpener(keyCode:code,modifiers:modifiers)
    }
}
// Only fixed enums, counts and a bounded duration leave this adapter. No AX
// labels, values, titles, URLs, process IDs or element IDs are diagnostics.
final class CodexControlDiagnostics {
    let started: Double
    let now: () -> Double
    var enableStatus = "failed"
    var visitedNodes=0,webAreasSeen=0,trustedWebAreas=0,missingURLWebAreas=0,rejectedURLWebAreas=0
    var buttonCount=0,menuCount=0,matchCount=0
    var scanLimited=false
    var limitReason="none"
    var actionReadiness="unknown",activationResponse="not-requested",scopeKind="none"
    var warmupRemainingMs=0
    var focusSource="none",focusStage="unknown",focusRole="none",focusDepth=0
    var focusHasDocument=false,focusHasWindow=false
    var focusAction="none"
    init(now: @escaping () -> Double) {self.now=now;started=now()}
    func beginScan() {
        visitedNodes=0;webAreasSeen=0;trustedWebAreas=0;missingURLWebAreas=0;rejectedURLWebAreas=0
        buttonCount=0;menuCount=0;matchCount=0
    }
    func record(_ node: CodexControlNode) {
        visitedNodes+=1
        if node.role == "AXWebArea" {
            webAreasSeen+=1
            if node.url == nil {missingURLWebAreas+=1}
            else if CodexControlSelection.mainWebArea(node.url) {trustedWebAreas+=1}
            else {rejectedURLWebAreas+=1}
        }
        if node.role == "AXButton" {buttonCount+=1}
        if node.role == "AXMenu" {menuCount+=1}
    }
    func limitError(_ reason: String = "nodes") -> BridgeError {
        scanLimited=true
        limitReason=["nodes","depth","children","time"].contains(reason) ? reason:"nodes"
        return failure("CONTROL_SCAN_LIMIT","目标界面检查已达到上限，请在 Codex 中手动操作。")
    }
    var snapshot: [String:Any] {
        func count(_ value: Int) -> Int {min(4096,max(0,value))}
        let elapsed=(now()-started)*1000
        return ["enableStatus":["already-enabled","requested","unsupported","failed"].contains(enableStatus) ? enableStatus:"failed",
            "visitedNodes":count(visitedNodes),"webAreasSeen":count(webAreasSeen),"trustedWebAreas":count(trustedWebAreas),
            "missingURLWebAreas":count(missingURLWebAreas),"rejectedURLWebAreas":count(rejectedURLWebAreas),
            "buttonCount":count(buttonCount),"menuCount":count(menuCount),"matchCount":count(matchCount),
            "elapsedMs":elapsed.isFinite ? Int(min(2000,max(0,elapsed))):2000,"scanLimited":scanLimited,"limitReason":limitReason,
            "actionReadiness":["warming","ready","unavailable","unknown"].contains(actionReadiness) ? actionReadiness:"unknown",
            "warmupRemainingMs":min(3000,max(0,warmupRemainingMs)),
            "activationResponse":["not-requested","accepted","unsupported","denied","failed"].contains(activationResponse) ? activationResponse:"failed",
            "scopeKind":["none","document","focused-input","owned-input"].contains(scopeKind) ? scopeKind:"none",
            "focusSource":["none","application","document","owned"].contains(focusSource) ? focusSource:"none",
            "focusStage":["unknown","missing","outside-document","container","editable-missing","scope-rejected","ready"].contains(focusStage) ? focusStage:"unknown",
            "focusRole":["none","text-area","text-field","web-area","group","scroll-area","window","button","search-field","secure-field","other"].contains(focusRole) ? focusRole:"other",
            "focusDepth":min(64,max(0,focusDepth)),"focusHasDocument":focusHasDocument,"focusHasWindow":focusHasWindow,
            "focusAction":["none","requested","confirmed","failed","cancelled"].contains(focusAction) ? focusAction:"failed"]
    }
}
struct CodexAccessibilityActivationIdentity: Hashable {
    let pid: Int32
    let launch: Date
}
// Chromium's complete AT mode is debounced for two seconds. An initiating
// gesture only requests readiness; no action or PTT start is scheduled here.
// Even an unsupported AX setter response can have requested the mode, because
// Chromium handles this attribute before forwarding it to its superclass.
final class CodexAccessibilityActivation {
    static let maximumProcesses=8
    private struct Request {let at:Double;var response:String}
    private var requests=[CodexAccessibilityActivationIdentity:Request]()
    func retainOnly(_ identities: Set<CodexAccessibilityActivationIdentity>) {
        requests=requests.filter{identities.contains($0.key)}
    }
    func retryFailedPreparation(identity:CodexAccessibilityActivationIdentity,now:Double) {
        if let request=requests[identity],!["accepted","unsupported"].contains(request.response),now-request.at>=5 {
            requests.removeValue(forKey:identity)
        }
    }
    func require(identity current: CodexAccessibilityActivationIdentity, now: Double,
                 diagnostics: CodexControlDiagnostics, activate: () throws -> String) throws {
        if requests[current] == nil {
            guard requests.count < Self.maximumProcesses else {
                diagnostics.actionReadiness="unavailable";diagnostics.activationResponse="failed";diagnostics.warmupRemainingMs=0
                throw failure("CONTROL_NOT_OPERABLE","Codex 命令键初始化记录已达到上限，请先关闭多余的 Codex 实例。")
            }
            // Store the attempt before the setter: thrown errors and an
            // unsupported superclass response must not cause repeated opt-ins.
            requests[current]=Request(at:now,response:"failed")
            diagnostics.actionReadiness="unavailable";diagnostics.activationResponse="failed";diagnostics.warmupRemainingMs=0
            let response=try activate()
            requests[current]?.response=["accepted","unsupported","denied","failed"].contains(response) ? response:"failed"
        }
        guard let request=requests[current] else {throw failure("CONTROL_NOT_OPERABLE","Codex 命令键初始化状态不可用。")}
        diagnostics.activationResponse=request.response
        let remaining=max(0,2.0-(now-request.at))
        diagnostics.warmupRemainingMs=remaining.isFinite ? Int(min(3000,ceil(remaining*1000))):0
        if ["accepted","unsupported"].contains(request.response),remaining > 0 {
            diagnostics.actionReadiness="warming"
            throw failure("CONTROL_INITIALIZING","Codex 正在准备辅助功能控件。")
        }
        diagnostics.actionReadiness="unavailable";diagnostics.warmupRemainingMs=0
        throw failure("CONTROL_NOT_OPERABLE","Codex 控件尚未提供可执行操作，请在 Codex 中手动检查；本次没有执行命令。")
    }
}
struct CodexComposerScope {let node:Int;let editable:Int}
enum CodexPhysicalHoldProof {
    struct Expected {let gestureId:String;let sourceKeyCode:Int;let bindingEpoch:Int}
    static let maximumBytes=2048
    static let maximumInteger=9007199254740991
    static func integer(_ value:Any?,minimum:Int=0,maximum:Int=maximumInteger) -> Int? {
        guard let value=value as? NSNumber,CFGetTypeID(value) != CFBooleanGetTypeID(),
              value.doubleValue.isFinite,value.doubleValue.rounded(.towardZero)==value.doubleValue,
              value.doubleValue>=Double(minimum),value.doubleValue<=Double(maximum) else{return nil}
        return value.intValue
    }
    static func request(_ command:[String:Any]) throws -> Expected {
        guard let id=command["gestureId"] as? String,!id.isEmpty,id.count<=160,
              id.range(of:"^[A-Za-z0-9:._-]+$",options:.regularExpression) != nil,
              let code=integer(command["sourceKeyCode"],maximum:127),!(54...63).contains(code),
              let epoch=integer(command["bindingEpoch"]) else {throw released()}
        return Expected(gestureId:id,sourceKeyCode:code,bindingEpoch:epoch)
    }
    static func released() -> BridgeError {
        failure("CONTROL_PRESS_RELEASED","实体按键已松开或本次手势已失效，没有启动听写。")
    }
    static func verify(_ bytes:Data,expected:Expected,secret:Data,nowMs:Double) -> Bool {
        guard !bytes.isEmpty,bytes.count<=maximumBytes,secret.count==32,nowMs.isFinite,
              let value=(try? JSONSerialization.jsonObject(with:bytes)) as? [String:Any],
              Set(value.keys)==["gestureId","sourceKeyCode","bindingEpoch","held","recordedAtMs","signature"],
              let id=value["gestureId"] as? String,id==expected.gestureId,
              integer(value["sourceKeyCode"],maximum:127)==expected.sourceKeyCode,
              integer(value["bindingEpoch"])==expected.bindingEpoch,
              let held=value["held"] as? NSNumber,CFGetTypeID(held)==CFBooleanGetTypeID(),held.boolValue,
              let recorded=integer(value["recordedAtMs"]),nowMs-Double(recorded)>=0,nowMs-Double(recorded)<=2000,
              let signature=value["signature"] as? String,signature.count==64,
              signature.range(of:"^[a-fA-F0-9]{64}$",options:.regularExpression) != nil,
              let canonical=try? JSONSerialization.data(withJSONObject:["nuphylab-native-hold-v1",id,expected.sourceKeyCode,expected.bindingEpoch,true,recorded],options:[.fragmentsAllowed,.withoutEscapingSlashes]) else{return false}
        var mac=[UInt8]();mac.reserveCapacity(32)
        var index=signature.startIndex
        for _ in 0..<32 {
            let end=signature.index(index,offsetBy:2)
            guard let byte=UInt8(signature[index..<end],radix:16) else{return false}
            mac.append(byte);index=end
        }
        // CryptoKit performs the authentication-code comparison in constant time.
        return HMAC<SHA256>.isValidAuthenticationCode(mac,authenticating:canonical,using:SymmetricKey(data:secret))
    }
    static func require(expected:Expected,secret:Data,read:() throws -> Data,nowMs:() -> Double) throws {
        guard let bytes=try? read(),verify(bytes,expected:expected,secret:secret,nowMs:nowMs()) else{throw released()}
    }
    static func privateFile(_ path:String) throws -> Data {
        let url=URL(fileURLWithPath:path).standardizedFileURL
        guard path.hasPrefix("/"),url.lastPathComponent != ".",url.lastPathComponent != ".." else{throw released()}
        let parent=Darwin.open(url.deletingLastPathComponent().path,O_RDONLY|O_CLOEXEC|O_DIRECTORY|O_NOFOLLOW)
        guard parent>=0 else{throw released()};defer{Darwin.close(parent)}
        var directory=stat()
        guard fstat(parent,&directory)==0,directory.st_uid==getuid(),directory.st_mode&S_IFMT==S_IFDIR,directory.st_mode&0o777==0o700 else{throw released()}
        let fd=openat(parent,url.lastPathComponent,O_RDONLY|O_CLOEXEC|O_NOFOLLOW)
        guard fd>=0 else{throw released()};defer{Darwin.close(fd)}
        var before=stat()
        guard fstat(fd,&before)==0,before.st_uid==getuid(),before.st_mode&S_IFMT==S_IFREG,before.st_mode&0o777==0o600,
              before.st_size>0,before.st_size<=maximumBytes else{throw released()}
        var buffer=[UInt8](repeating:0,count:maximumBytes+1),count=0
        while count<buffer.count {
            let amount=buffer.withUnsafeMutableBytes { raw in Darwin.read(fd,raw.baseAddress!.advanced(by:count),raw.count-count) }
            if amount<0,errno==EINTR {continue}
            guard amount>=0 else{throw released()}
            if amount==0 {break};count+=amount
        }
        var current=stat(),directoryAfter=stat()
        guard count>0,count<=maximumBytes,fstat(parent,&directoryAfter)==0,
              directoryAfter.st_dev==directory.st_dev,directoryAfter.st_ino==directory.st_ino,
              directoryAfter.st_uid==getuid(),directoryAfter.st_mode&S_IFMT==S_IFDIR,directoryAfter.st_mode&0o777==0o700,
              fstatat(parent,url.lastPathComponent,&current,AT_SYMLINK_NOFOLLOW)==0,
              current.st_dev==before.st_dev,current.st_ino==before.st_ino,current.st_uid==getuid(),
              current.st_mode&S_IFMT==S_IFREG,current.st_mode&0o777==0o600,current.st_size==count else{throw released()}
        return Data(buffer.prefix(count))
    }
    static func checker(_ command:[String:Any],environment:[String:String]=ProcessInfo.processInfo.environment) throws -> () throws -> Void {
        let expected=try request(command)
        // The helper receives a dedicated hold-proof key. The main native-key
        // signing key stays inside the host/server verifier boundary.
        guard let encoded=environment["AIR_STUDIO_NATIVE_HOLD_SECRET"],let secret=Data(base64Encoded:encoded),secret.count==32,
              secret.base64EncodedString()==encoded,let path=environment["AIR_STUDIO_NATIVE_HOLD_PATH"],!path.isEmpty else{throw released()}
        return {try require(expected:expected,secret:secret,read:{try privateFile(path)},nowMs:{ProcessInfo.processInfo.systemUptime*1000})}
    }
}
enum CodexForegroundActivation {
    static func prepare(requireHeld:() throws -> Void,sameProcess:() throws -> Void,isForeground:() -> Bool,
                        allowActivation:Bool,existingCount:Int,activate:() -> Bool,now:() -> Double,deadline:Double,settle:() -> Void) throws {
        try requireHeld();try sameProcess()
        if isForeground() {return}
        guard allowActivation,existingCount==1 else {throw failure("TARGET_NOT_FOREGROUND","请先打开唯一的 Codex 聊天窗口，再按住听写键。")}
        try requireHeld();try sameProcess()
        guard now().isFinite,now()<=deadline else {throw failure("CONTROL_TARGET_CHANGED","Codex 聊天窗口尚未就绪，本次没有启动听写。")}
        guard activate() else {throw failure("CONTROL_TARGET_CHANGED","无法切换到原 Codex 聊天窗口，请先打开聊天后重试。")}
        while true {
            try requireHeld();try sameProcess()
            if isForeground() {return}
            guard now().isFinite,now()<=deadline else {throw failure("CONTROL_TARGET_CHANGED","Codex 聊天窗口尚未就绪，本次没有启动听写。")}
            settle()
        }
    }
}
enum CodexComposerSelection {
    static let editableRoles: Set<String> = ["AXTextArea","AXTextField"]
    static let containerRoles: Set<String> = ["AXWebArea","AXGroup","AXScrollArea","AXSplitGroup"]
    static func roleKind(_ role:String) -> String {
        switch role {
        case "AXTextArea":return "text-area"
        case "AXTextField":return "text-field"
        case "AXWebArea":return "web-area"
        case "AXGroup","AXSplitGroup":return "group"
        case "AXScrollArea":return "scroll-area"
        case "AXWindow":return "window"
        case "AXButton":return "button"
        case "AXSearchField":return "search-field"
        case "AXSecureTextField":return "secure-field"
        default:return "other"
        }
    }
    static func uniqueEditable(root: Int, expected: Int, read: (Int) throws -> CodexControlNode,
                               check: () throws -> Void, diagnostics: CodexControlDiagnostics?) throws -> Bool {
        var queue=[(root,0)],offset=0,seen=Set<Int>(),found=false
        while offset < queue.count {
            try check()
            let (id,depth)=queue[offset];offset+=1
            if !seen.insert(id).inserted {continue}
            guard seen.count <= CodexControlSelection.maximumNodes else {throw diagnostics?.limitError("nodes") ?? failure("CONTROL_SCAN_LIMIT","输入区域检查已达到上限。")}
            guard depth <= CodexControlSelection.maximumDepth else {throw diagnostics?.limitError("depth") ?? failure("CONTROL_SCAN_LIMIT","输入区域检查已达到上限。")}
            let node=try read(id)
            if node.role == "AXWebArea",!CodexControlSelection.mainWebArea(node.url) {continue}
            if ["AXSearchField","AXSecureTextField"].contains(node.role) {return false}
            if editableRoles.contains(node.role) {
                guard id == expected,!found else {return false}
                found=true
            }
            // Only roles and child structure are inspected. Static text is a
            // leaf, and no text, AXValue, title or description is requested.
            if node.role == "AXStaticText" {continue}
            guard node.children.count <= CodexControlSelection.maximumNodes,
                  queue.count + node.children.count <= CodexControlSelection.maximumNodes * 2 else {throw diagnostics?.limitError("children") ?? failure("CONTROL_SCAN_LIMIT","输入区域检查已达到上限。")}
            queue.append(contentsOf:node.children.map{($0,depth+1)})
        }
        return found
    }
    static func ancestry(from start: Int, through document: Int, window: Int,
                         read: (Int) throws -> CodexControlNode, parent: (Int) throws -> Int?,
                         check: () throws -> Void, diagnostics: CodexControlDiagnostics?,forFocus:Bool=false) throws -> [Int] {
        var chain=[Int](),seen=Set<Int>(),current: Int?=start
        func record() {
            guard forFocus else{return}
            diagnostics?.focusDepth=min(64,chain.count)
            diagnostics?.focusHasDocument=chain.contains(document);diagnostics?.focusHasWindow=chain.contains(window)
        }
        defer {record()}
        while let id=current {
            try check()
            guard seen.insert(id).inserted else {throw failure("CONTROL_TARGET_CHANGED","输入区域的归属已改变，请重新点击 Codex 输入框。")}
            guard chain.count <= CodexControlSelection.maximumDepth else {throw diagnostics?.limitError("depth") ?? failure("CONTROL_SCAN_LIMIT","输入区域检查已达到上限。")}
            let node=try read(id)
            if (node.role == "AXWebArea" && id != document) ||
                (id == document && (node.role != "AXWebArea" || !CodexControlSelection.mainWebArea(node.url))) {
                throw failure("CONTROL_FOCUS_REQUIRED","请先点击当前 Codex 聊天的输入框，再按住听写键。")
            }
            chain.append(id)
            if id == window {break}
            current=try parent(id)
        }
        guard chain.contains(document),chain.last == window,
              let docPosition=chain.firstIndex(of:document),let windowPosition=chain.firstIndex(of:window),docPosition < windowPosition else {
            throw failure("CONTROL_FOCUS_REQUIRED","请先点击当前 Codex 聊天的输入框，再按住听写键。")
        }
        return chain
    }
    // An application-level AX focus can be the native web container rather
    // than the renderer's actual focused input. Chromium exposes the focused
    // renderer element through the trusted WebArea's public focus getter.
    // Only a proven non-window ancestor container may use this route; a native search,
    // button, unrelated editable, or generic in-document group never may.
    static func focusedChain(document:Int,window:Int,focused:Int?,read:(Int) throws -> CodexControlNode,
                             parent:(Int) throws -> Int?,check:() throws -> Void,
                             diagnostics:CodexControlDiagnostics?,documentFocused:(() throws -> Int?)?=nil) throws -> [Int] {
        diagnostics?.focusSource="application";diagnostics?.focusStage="missing";diagnostics?.focusRole="none"
        diagnostics?.focusDepth=0;diagnostics?.focusHasDocument=false;diagnostics?.focusHasWindow=false
        guard let focused=focused else {throw failure("CONTROL_FOCUS_REQUIRED","请先点击当前 Codex 聊天的输入框，再按住听写键。")}
        let appNode=try read(focused)
        diagnostics?.focusRole=roleKind(appNode.role)
        var resolved=focused
        if focused != window,containerRoles.contains(appNode.role),let documentFocused=documentFocused {
            let documentChain=try ancestry(from:document,through:document,window:window,read:read,parent:parent,check:check,diagnostics:diagnostics)
            if documentChain.contains(focused) {
                diagnostics?.focusStage="container";diagnostics?.focusSource="document"
                guard let actual=try documentFocused() else {
                    diagnostics?.focusStage="missing";diagnostics?.focusRole="none"
                    throw failure("CONTROL_FOCUS_REQUIRED","请先点击当前 Codex 聊天的输入框，再按住听写键。")
                }
                resolved=actual;diagnostics?.focusRole=roleKind(try read(actual).role)
            }
        }
        diagnostics?.focusStage="outside-document"
        return try ancestry(from:resolved,through:document,window:window,read:read,parent:parent,check:check,diagnostics:diagnostics,forFocus:true)
    }
    static func select(document: Int, window: Int, focused: Int?, read: (Int) throws -> CodexControlNode,
                       parent: (Int) throws -> Int?, check: () throws -> Void,
                       diagnostics: CodexControlDiagnostics? = nil,
                       metadata: ((Int) throws -> CodexControlNode)? = nil,
                       structure: ((Int) throws -> CodexControlNode)? = nil,
                       documentFocused: (() throws -> Int?)? = nil) throws -> CodexComposerScope {
        func structuralRead(_ id: Int) throws -> CodexControlNode {
            if let metadata=metadata {return try metadata(id)}
            return try read(id)
        }
        let chain=try focusedChain(document:document,window:window,focused:focused,read:structuralRead,parent:parent,check:check,
            diagnostics:diagnostics,documentFocused:documentFocused)
        diagnostics?.focusStage="editable-missing"
        guard let editable=try chain.first(where:{try editableRoles.contains(structuralRead($0).role)}),
              let editablePosition=chain.firstIndex(of:editable),let documentPosition=chain.firstIndex(of:document),editablePosition < documentPosition else {
            throw failure("CONTROL_FOCUS_REQUIRED","请先点击当前 Codex 聊天的输入框，再按住听写键。")
        }
        // Closest enclosing scope wins only when it contains the actual
        // focused editable and one exact microphone. Never pick a window's
        // first microphone or follow focus on an owned release.
        diagnostics?.focusStage="scope-rejected"
        for scope in chain[(editablePosition+1)...documentPosition] {
            try check()
            guard try CodexControlSelection.contains(root:scope,target:editable,read:read,check:check,diagnostics:diagnostics) else {continue}
            func structureRead(_ id: Int) throws -> CodexControlNode {
                if let structure=structure {return try structure(id)}
                return try read(id)
            }
            guard try uniqueEditable(root:scope,expected:editable,read:structureRead,check:check,diagnostics:diagnostics) else {
                throw failure("CONTROL_FOCUS_REQUIRED","无法确认当前输入区域，请先点击 Codex 聊天输入框，再按住听写键。")
            }
            do {
                _ = try CodexControlSelection.select(root:scope,action:.dictation,read:read,check:check,diagnostics:diagnostics,dictationPhase:"down")
                diagnostics?.focusStage="ready"
                return CodexComposerScope(node:scope,editable:editable)
            } catch let error as BridgeError where error.code == "CONTROL_NOT_FOUND" {continue}
        }
        throw failure("CONTROL_FOCUS_REQUIRED","无法确认当前输入框的听写控件，请重新点击 Codex 聊天输入框。")
    }
    static func automatic(document:Int,window:Int,read:(Int) throws -> CodexControlNode,
                          metadata:@escaping (Int) throws -> CodexControlNode,structure:@escaping (Int) throws -> CodexControlNode,
                          parent:(Int) throws -> Int?,check:() throws -> Void,diagnostics:CodexControlDiagnostics?) throws -> CodexComposerScope {
        var queue=[(document,0)],offset=0,seen=Set<Int>(),selected:CodexComposerScope?
        while offset<queue.count {
            try check()
            let(id,depth)=queue[offset];offset+=1
            if !seen.insert(id).inserted {continue}
            guard seen.count<=CodexControlSelection.maximumNodes,depth<=CodexControlSelection.maximumDepth else {
                throw diagnostics?.limitError(depth>CodexControlSelection.maximumDepth ? "depth":"nodes") ?? failure("CONTROL_SCAN_LIMIT","输入区域检查已达到上限。")
            }
            let node=try structure(id)
            if node.role=="AXWebArea",id != document {continue}
            if node.role=="AXStaticText" {continue}
            // The installed composer is a multiline ProseMirror textbox.
            // Generic single-line fields, search and secure inputs are never
            // automatic destinations, even when keyboard focus is elsewhere.
            if node.role=="AXTextArea" {
                do {
                    let candidate=try select(document:document,window:window,focused:id,read:read,parent:parent,check:check,
                        diagnostics:diagnostics,metadata:metadata,structure:structure)
                    let microphone=try CodexControlSelection.select(root:candidate.node,action:.dictation,read:read,check:check,
                        diagnostics:diagnostics,dictationPhase:"down")
                    if ["idle","not-operable"].contains(microphone.state) {
                        guard selected == nil else {throw failure("CONTROL_AMBIGUOUS","当前有多个可听写的聊天输入框，请先选择要操作的聊天。")}
                        selected=candidate
                    }
                } catch let error as BridgeError where error.code=="CONTROL_FOCUS_REQUIRED" || error.code=="CONTROL_NOT_FOUND" { }
            }
            guard node.children.count<=CodexControlSelection.maximumNodes,
                  queue.count+node.children.count<=CodexControlSelection.maximumNodes*2 else {
                throw diagnostics?.limitError("children") ?? failure("CONTROL_SCAN_LIMIT","输入区域检查已达到上限。")
            }
            queue.append(contentsOf:node.children.map{($0,depth+1)})
        }
        guard let selected=selected else {throw failure("CONTROL_FOCUS_REQUIRED","没有找到唯一可听写的聊天输入框，请先打开 Codex 聊天。")}
        return selected
    }
    static func focusAutomatically(document:Int,window:Int,read:(Int) throws -> CodexControlNode,
                                   metadata:@escaping (Int) throws -> CodexControlNode,structure:@escaping (Int) throws -> CodexControlNode,
                                   parent:(Int) throws -> Int?,check:() throws -> Void,diagnostics:CodexControlDiagnostics?,
                                   requireHeld:() throws -> Void,sameTarget:() throws -> Void,canFocus:(Int) throws -> Bool,
                                   focus:(Int) throws -> Void,focused:() throws -> Int?,documentFocused:(() throws -> Int?)?,
                                   settle:() -> Void) throws -> CodexComposerScope {
        do {
            try requireHeld();try sameTarget()
            let candidate=try automatic(document:document,window:window,read:read,metadata:metadata,structure:structure,
                parent:parent,check:check,diagnostics:diagnostics)
            try requireHeld();try sameTarget()
            let current=try automatic(document:document,window:window,read:read,metadata:metadata,structure:structure,
                parent:parent,check:check,diagnostics:diagnostics)
            guard current.node==candidate.node,current.editable==candidate.editable,try canFocus(candidate.editable) else {
                throw failure("CONTROL_FOCUS_REQUIRED","当前聊天输入框暂时无法聚焦，本次没有启动听写。")
            }
            try requireHeld();try sameTarget();try check()
            diagnostics?.focusAction="requested"
            try focus(candidate.editable)
            try requireHeld();try sameTarget()
            for attempt in 0..<3 {
                try requireHeld();try sameTarget();try check()
                do {
                    let confirmed=try select(document:document,window:window,focused:focused(),read:read,parent:parent,check:check,
                        diagnostics:diagnostics,metadata:metadata,structure:structure,documentFocused:documentFocused)
                    guard confirmed.node==candidate.node,confirmed.editable==candidate.editable else {
                        throw failure("CONTROL_TARGET_CHANGED","输入焦点已改变，本次没有启动听写。")
                    }
                    diagnostics?.focusAction="confirmed"
                    return confirmed
                } catch let error as BridgeError where error.code=="CONTROL_FOCUS_REQUIRED" && attempt<2 {settle()}
            }
            throw failure("CONTROL_FOCUS_REQUIRED","无法确认聊天输入框已聚焦，本次没有启动听写。")
        } catch let error as BridgeError {
            diagnostics?.focusAction=error.code=="CONTROL_PRESS_RELEASED" ? "cancelled":"failed"
            throw error
        }
    }
}
enum CodexControlSelection {
    static let maximumNodes = 4096
    static let maximumDepth = 64
    static let maximumSeconds = 1.5
    static let controlRoles: Set<String> = ["AXButton","AXMenuItem","AXCheckBox"]
    static let textRoles: Set<String> = ["AXStaticText","AXTextArea","AXTextField","AXSearchField","AXSecureTextField"]
    static func mainWebArea(_ url: URL?) -> Bool {
        guard let url=url,let parts=URLComponents(url:url,resolvingAgainstBaseURL:false) else{return false}
        // These are the installed app's main and detached renderer documents.
        // In particular app://fs and embedded http(s) pages are not trusted UI.
        return parts.scheme == "app" && parts.host == "-" && parts.port == nil && parts.user == nil && parts.password == nil &&
            ["/index.html","/detached-window.html"].contains(parts.path)
    }
    static func decision(_ node: CodexControlNode, id: Int, action: CodexControlAction, dictationPhase: String? = nil) throws -> CodexControlDecision? {
        guard action == .dictation ? node.role == "AXButton" : controlRoles.contains(node.role) else{return nil}
        let labels=Set([node.title,node.description].compactMap{$0})
        if action.momentary {
            guard node.role == "AXButton" else{return nil}
            let exact:Set<String>
            switch action {
            case .approve:exact=["Allow once","允许一次"]
            case .decline:exact=["Deny","拒绝"]
            case .sendPrompt:exact=["Send","发送","Queue","排队"]
            default:return nil
            }
            guard !labels.isDisjoint(with:exact) else{return nil}
            // Reject conflicting labels, expanded grants, and stop/resume.
            guard labels.allSatisfy({$0.isEmpty || exact.contains($0)}) else {throw failure("CONTROL_AMBIGUOUS","当前操作按钮含义不明确，本次未执行。")}
            return CodexControlDecision(node:id,state:node.enabled ? (node.actions.contains("AXPress") ? "available":"not-operable"):"disabled",
                expectedState:nil,actionable:node.enabled && node.actions.contains("AXPress"))
        }
        let states: Set<String>
        if action == .dictation {
            states=Set(labels.compactMap { label in
                switch label {
                case "Dictate","听写": return "idle"
                case "Stop dictation","停止听写": return "recording"
                case "Starting dictation; click to cancel","正在启动听写；点击可取消": return "starting"
                case "Finishing dictation","正在完成听写": return "finishing"
                default: return nil
                }
            })
        } else {
            states=Set(labels.compactMap { label in
                switch label {
                case "Enable fast mode","启用快速模式": return "standard"
                case "Enable standard mode","启用标准模式": return "fast"
                default: return nil
                }
            })
        }
        guard !states.isEmpty else{return nil}
        guard states.count == 1,let state=states.first else {throw failure("CONTROL_AMBIGUOUS","目标控件的状态不明确，请在 Codex 中手动检查。")}
        if action == .dictation,let phase=dictationPhase {
            let wanted=phase == "down" ? state == "idle" : ["recording","starting"].contains(state)
            if !wanted {return CodexControlDecision(node:id,state:state,expectedState:nil,actionable:false)}
        } else if ["starting","finishing"].contains(state) {return CodexControlDecision(node:id,state:state,expectedState:nil,actionable:false)}
        guard node.enabled else{return CodexControlDecision(node:id,state:"disabled",expectedState:nil,actionable:false)}
        guard node.actions.contains("AXPress") else{return CodexControlDecision(node:id,state:"not-operable",expectedState:nil,actionable:false)}
        let expected=action == .dictation ? (state == "idle" ? "recording":"idle") : (state == "standard" ? "fast":"standard")
        return CodexControlDecision(node:id,state:state,expectedState:expected,actionable:true)
    }
    static func modelPicker(_ node: CodexControlNode, id: Int) -> CodexControlDecision? {
        guard node.role == "AXButton",[node.title,node.description,node.help].compactMap({$0}).contains(where:{["Select model","选择模型","Select effort","选择推理强度"].contains($0)}) else{return nil}
        return CodexControlDecision(node:id,state:node.enabled ? "model-picker":"disabled",expectedState:nil,actionable:node.enabled && node.actions.contains("AXPress"))
    }
    static func scan(root: Int, read: (Int) throws -> CodexControlNode, check: () throws -> Void,
                     diagnostics: CodexControlDiagnostics? = nil, stopAtFirstMatch: Bool = false, stopAtDocuments: Bool = false,
                     match: (CodexControlNode,Int) throws -> CodexControlDecision?) throws -> CodexControlDecision {
        diagnostics?.beginScan()
        var queue: [(Int,Int,Int?)]=[(root,0,nil)],offset=0,seen=Set<Int>(),matches=[CodexControlDecision]()
        while offset < queue.count {
            try check()
            let (id,depth,parentMenu)=queue[offset];offset+=1
            if !seen.insert(id).inserted {continue}
            guard seen.count <= maximumNodes else {throw diagnostics?.limitError("nodes") ?? failure("CONTROL_SCAN_LIMIT","目标界面检查已达到上限，请在 Codex 中手动操作。")}
            guard depth <= maximumDepth else {throw diagnostics?.limitError("depth") ?? failure("CONTROL_SCAN_LIMIT","目标界面检查已达到上限，请在 Codex 中手动操作。")}
            let node=try read(id)
            diagnostics?.record(node)
            if node.role == "AXWebArea" && !mainWebArea(node.url) {continue}
            let menu=node.role == "AXMenu" ? id:parentMenu
            if var candidate=try match(node,id) {
                candidate.menu=menu;matches.append(candidate);diagnostics?.matchCount+=1
                // Readiness probes may stop early because no element is
                // acted on. Action selection scans fully to reject duplicates.
                if stopAtFirstMatch {return candidate}
            }
            if stopAtDocuments && node.role == "AXWebArea" {continue}
            if textRoles.contains(node.role) {continue}
            guard node.children.count <= maximumNodes,queue.count + node.children.count <= maximumNodes * 2 else {throw diagnostics?.limitError("children") ?? failure("CONTROL_SCAN_LIMIT","目标界面检查已达到上限，请在 Codex 中手动操作。")}
            queue.append(contentsOf:node.children.map{($0,depth+1,menu)})
        }
        guard !matches.isEmpty else {throw failure("CONTROL_NOT_FOUND","未找到可确认的目标控件，请在 Codex 中手动操作。")}
        // A disabled or starting duplicate is still ambiguous context. Never
        // choose the first apparent microphone or speed option in the window.
        guard matches.count == 1 else {throw failure("CONTROL_AMBIGUOUS","存在多个目标控件，请在 Codex 中手动选择。")}
        return matches[0]
    }
    static func select(root: Int, action: CodexControlAction, read: (Int) throws -> CodexControlNode,
                       check: () throws -> Void, diagnostics: CodexControlDiagnostics? = nil, dictationPhase: String? = nil) throws -> CodexControlDecision {
        try scan(root:root,read:read,check:check,diagnostics:diagnostics,match:{try decision($0,id:$1,action:action,dictationPhase:dictationPhase)})
    }
    static func documentRoot(root: Int, read: (Int) throws -> CodexControlNode,
                             check: () throws -> Void, diagnostics: CodexControlDiagnostics? = nil) throws -> Int {
        try scan(root:root,read:read,check:check,diagnostics:diagnostics,stopAtDocuments:true,
            match:{node,id in node.role == "AXWebArea" && mainWebArea(node.url)
                ? CodexControlDecision(node:id,state:"document",expectedState:nil,actionable:false):nil}).node
    }
    static func selectModelPicker(root: Int, read: (Int) throws -> CodexControlNode, check: () throws -> Void, diagnostics: CodexControlDiagnostics? = nil) throws -> CodexControlDecision {
        try scan(root:root,read:read,check:check,diagnostics:diagnostics,match:{modelPicker($0,id:$1)})
    }
    static func actionReadinessWitness(root: Int, read: (Int) throws -> CodexControlNode,
                                       check: () throws -> Void, diagnostics: CodexControlDiagnostics? = nil) throws -> Bool {
        do {
            _ = try scan(root:root,read:read,check:check,diagnostics:diagnostics,stopAtFirstMatch:true,match:{node,id in
                guard let candidate=try decision(node,id:id,action:.dictation),candidate.actionable,
                      ["idle","recording"].contains(candidate.state) else {return nil}
                return candidate
            })
            return true
        } catch let error as BridgeError where error.code == "CONTROL_NOT_FOUND" {return false}
    }
    static func contains(root: Int, target: Int, read: (Int) throws -> CodexControlNode, check: () throws -> Void, diagnostics: CodexControlDiagnostics? = nil) throws -> Bool {
        do {
            _ = try scan(root:root,read:read,check:check,diagnostics:diagnostics,match:{_,id in id == target ? CodexControlDecision(node:id,state:"present",expectedState:nil,actionable:false):nil})
            return true
        } catch let error as BridgeError where error.code == "CONTROL_NOT_FOUND" {return false}
    }
}
enum CodexApprovalSelection {
    // One visible, compact pair. Never combine a permanent permission selector
    // with a Cancel button elsewhere, nor choose an expanded/always grant.
    static func scope(document:Int,read:(Int) throws -> CodexControlNode,parent:(Int) throws -> Int?,check:() throws -> Void) throws -> Int {
        let yes=try CodexControlSelection.select(root:document,action:.approve,read:read,check:check)
        let no=try CodexControlSelection.select(root:document,action:.decline,read:read,check:check)
        var current=yes.node,ancestors=Set<Int>()
        for _ in 0..<7 {
            try check()
            guard let next=try parent(current),next != document,ancestors.insert(next).inserted else{break}
            current=next
            var queue=[current],seen=Set<Int>(),found=Set<Int>(),overflow=false
            while let id=queue.popLast() {
                try check()
                if !seen.insert(id).inserted {continue}
                if seen.count>96 {overflow=true;break}
                let node=try read(id)
                if ["AXWindow","AXWebArea","AXMenu","AXTextArea","AXTextField","AXSearchField","AXSecureTextField"].contains(node.role) {overflow=true;break}
                if id==yes.node || id==no.node {found.insert(id)}
                if node.role=="AXStaticText" {continue}
                if queue.count+node.children.count>192 {overflow=true;break}
                queue.append(contentsOf:node.children)
            }
            if overflow {break}
            if found==Set([yes.node,no.node]) {return current}
        }
        throw failure("CONTROL_NOT_FOUND","当前没有可确认的批准请求，本次未执行。")
    }
}
enum CodexControlPreparation {
    static func applicationRoot(readRole: () throws -> String?, sameTarget: () throws -> Void) throws {
        try sameTarget()
        guard try readRole() == "AXApplication" else {
            throw failure("CONTROL_NOT_FOUND","无法确认 Codex 的应用辅助功能入口，请在 Codex 中手动操作。")
        }
        try sameTarget()
    }
    static func prepare(root: Int, read: (Int) throws -> CodexControlNode,
                        check: () throws -> Void, sameTarget: () throws -> Void,
                        enable: () throws -> String, settle: () -> Void,
                        diagnostics: CodexControlDiagnostics) throws {
        func inspect() throws {
            try sameTarget()
            do {
                _ = try CodexControlSelection.scan(root:root,read:read,check:check,diagnostics:diagnostics,stopAtFirstMatch:true,
                    match:{node,id in node.role == "AXWebArea" && CodexControlSelection.mainWebArea(node.url)
                        ? CodexControlDecision(node:id,state:"tree-ready",expectedState:nil,actionable:false):nil})
            }
            catch let error as BridgeError where error.code == "CONTROL_NOT_FOUND" {}
            try sameTarget()
        }
        try inspect()
        if diagnostics.trustedWebAreas > 0 {diagnostics.enableStatus="already-enabled";return}
        try sameTarget()
        diagnostics.enableStatus=try enable()
        try sameTarget()
        // Chromium exposes its renderer tree asynchronously after this opt-in.
        // Never open a menu or press a control until a trusted tree is present.
        for _ in 0..<4 {
            settle();try inspect()
            if diagnostics.trustedWebAreas > 0 {return}
        }
        throw failure("CONTROL_NOT_FOUND","Codex 的辅助功能界面尚未就绪，请稍后再按实体命令键。")
    }
}
// AXVisibleChildren is only a viewport subset (and may be empty on window
// containers). It cannot replace AXChildren when locating a renderer document.
// Keep one bounded reader for the complete accessibility hierarchy.
enum CodexControlChildren {
    static func read<Element>(count: (String) -> (AXError,Int),
                              values: (String,Int) -> (AXError,[Element]?),
                              check: () throws -> Void, diagnostics: CodexControlDiagnostics) throws -> [Element] {
        try check()
        let attribute=kAXChildrenAttribute
        let (status,size)=count(attribute)
        if status == .attributeUnsupported || status == .noValue {return []}
        guard status == .success,size>=0 else {throw failure("CONTROL_READ_FAILED","暂时无法读取目标控件，请在 Codex 中手动操作。")}
        guard size<=CodexControlSelection.maximumNodes else {throw diagnostics.limitError("children")}
        if size==0 {return []}
        try check()
        let (readStatus,children)=values(attribute,size)
        guard readStatus == .success,let children=children,children.count==size else {
            throw failure("CONTROL_READ_FAILED","暂时无法读取目标控件，请在 Codex 中手动操作。")
        }
        return children
    }
}
enum CodexControlRunner {
    // A delivered owned stop is asynchronous. Observe, never press it again;
    // keep both a sample cap and the existing whole-operation deadline.
    static let maximumReleaseObservations = 40
    static func run(action: CodexControlAction, initial: CodexControlContext, root: Int,
                    context: () throws -> CodexControlContext?, read: (Int) throws -> CodexControlNode,
                    press: (Int) throws -> Void, now: () -> Double, settle: () -> Void,
                    openModelPicker: (() throws -> Void)? = nil, cancelMenu: ((Int) throws -> Bool)? = nil,
                    deadline suppliedDeadline: Double? = nil, diagnostics: CodexControlDiagnostics? = nil,
                    prepareAccessibility: (() throws -> String)? = nil,
                    readApplicationRole: (() throws -> String?)? = nil,
                    readDocumentNode: ((Int) throws -> CodexControlNode)? = nil, dictationPhase: String? = nil,
                    resolveDictationScope: ((Int) throws -> Int)? = nil,
                    resolveCommandScope: ((Int) throws -> Int)? = nil,
                    ensureActionReadiness: ((Bool) throws -> Void)? = nil) throws -> [String:Any] {
        guard initial.bundleID == "com.openai.codex",initial.pid > 0 else {throw failure("TARGET_NOT_FOREGROUND","请先把 Codex 切到前台，再按实体命令键。")}
        let deadline=suppliedDeadline ?? now()+CodexControlSelection.maximumSeconds
        func check() throws {
            guard now().isFinite,now() <= deadline else {throw diagnostics?.limitError("time") ?? failure("CONTROL_SCAN_LIMIT","目标界面检查已达到上限，请在 Codex 中手动操作。")}
        }
        func sameTarget() throws {
            try check()
            guard try context() == initial else {throw failure("CONTROL_TARGET_CHANGED","前台窗口已改变，请确认 Codex 当前窗口后重试。")}
        }
        try sameTarget()
        if let readApplicationRole=readApplicationRole {
            try CodexControlPreparation.applicationRoot(readRole:readApplicationRole,sameTarget:sameTarget)
        }
        func documentRead(_ id: Int) throws -> CodexControlNode {
            if let readDocumentNode=readDocumentNode {return try readDocumentNode(id)}
            return try read(id)
        }
        if let prepareAccessibility=prepareAccessibility,let diagnostics=diagnostics {
            try CodexControlPreparation.prepare(root:root,read:documentRead,check:check,sameTarget:sameTarget,
                enable:prepareAccessibility,settle:settle,diagnostics:diagnostics)
        }
        let documentRoot=try readDocumentNode.map { try CodexControlSelection.documentRoot(root:root,read:$0,check:check,diagnostics:diagnostics) } ?? root
        if readDocumentNode != nil {diagnostics?.scopeKind="document"}
        func sameDocument() throws {
            try sameTarget()
            if readDocumentNode != nil {
                let document=try documentRead(documentRoot)
                guard document.role == "AXWebArea",CodexControlSelection.mainWebArea(document.url) else {
                    throw failure("CONTROL_TARGET_CHANGED","Codex 当前文档已改变，请重新点击聊天输入框后按键。")
                }
            }
        }
        let contentRoot:Int
        if action == .dictation {contentRoot=try resolveDictationScope?(documentRoot) ?? documentRoot}
        else if action.momentary {
            guard let resolveCommandScope=resolveCommandScope else {throw failure("CONTROL_NOT_FOUND","当前没有可确认的操作区域。")}
            contentRoot=try resolveCommandScope(documentRoot)
        } else {contentRoot=documentRoot}
        var openedMenu=false
        let selected: CodexControlDecision
        do {selected=try CodexControlSelection.select(root:contentRoot,action:action,read:read,check:check,diagnostics:diagnostics,dictationPhase:dictationPhase)}
        catch let error as BridgeError where error.code == "CONTROL_NOT_FOUND" && action == .toggleFastMode {
            try sameTarget()
            do {
                let picker=try CodexControlSelection.selectModelPicker(root:contentRoot,read:read,check:check,diagnostics:diagnostics)
                if picker.state != "disabled" {try sameDocument();try ensureActionReadiness?(picker.actionable)}
                guard picker.actionable else {throw failure("CONTROL_NOT_OPERABLE","模型选择控件当前不可操作，请在 Codex 中手动检查。")}
                guard let refreshed=CodexControlSelection.modelPicker(try read(picker.node),id:picker.node),refreshed.actionable else {throw failure("CONTROL_TARGET_CHANGED","目标控件已改变，请在 Codex 中确认后重试。")}
                try sameDocument();try press(picker.node);openedMenu=true
            } catch let pickerError as BridgeError where pickerError.code == "CONTROL_NOT_FOUND" {
                guard let openModelPicker=openModelPicker else {throw error}
                // A shortcut may expose a menu only after action readiness is
                // established. It is never a fallback for missing AT metadata.
                try sameDocument()
                var ready=false
                if readDocumentNode != nil {ready=try CodexControlSelection.actionReadinessWitness(root:documentRoot,read:read,check:check,diagnostics:diagnostics)}
                try sameDocument();try ensureActionReadiness?(ready)
                try sameDocument();try openModelPicker();openedMenu=true
            }
            var found: CodexControlDecision?
            for _ in 0..<4 {
                settle();try sameTarget()
                do {found=try CodexControlSelection.select(root:contentRoot,action:action,read:read,check:check,diagnostics:diagnostics,dictationPhase:dictationPhase);break}
                catch let waiting as BridgeError where waiting.code == "CONTROL_NOT_FOUND" {continue}
            }
            guard let found=found else {throw failure("CONTROL_NOT_FOUND","未找到可确认的两态速度控件，请在 Codex 中手动操作。")}
            selected=found
        }
        try sameDocument()
        if selected.actionable || selected.state == "not-operable" {
            diagnostics?.actionReadiness=selected.actionable ? "ready":"unavailable"
            try ensureActionReadiness?(selected.actionable)
        }
        func result(performed: Bool, state: String, confirmation: String) -> [String:Any] {
            var output: [String:Any] = ["performed":performed,"observedState":state,"confirmation":confirmation]
            if action == .dictation,let phase=dictationPhase {output["released"]=phase == "up" && (performed || ["idle","finishing"].contains(state))}
            if action == .toggleFastMode {
                var dismissed=false
                if openedMenu,let menu=selected.menu,let cancelMenu=cancelMenu {
                    do {
                        try sameTarget()
                        if try cancelMenu(menu) {
                            settle();try sameTarget()
                            dismissed = try !CodexControlSelection.contains(root:contentRoot,target:menu,read:read,check:check,diagnostics:diagnostics)
                        }
                    } catch {dismissed=false}
                }
                output["menuOpened"]=openedMenu;output["menuDismissed"]=dismissed
            }
            if let diagnostics=diagnostics {output["controlDiagnostic"]=diagnostics.snapshot}
            return output
        }
        guard selected.actionable else {return result(performed:false,state:selected.state,confirmation:"not-performed")}
        // Recheck the exact element and focus immediately before the one press.
        let refreshed=try CodexControlSelection.decision(read(selected.node),id:selected.node,action:action,dictationPhase:dictationPhase)
        guard let refreshed=refreshed,refreshed.actionable,refreshed.state == selected.state else {throw failure("CONTROL_TARGET_CHANGED","目标控件已改变，请在 Codex 中确认后重试。")}
        try sameDocument()
        if action.momentary {
            guard try resolveCommandScope?(documentRoot)==contentRoot,
                  try CodexControlSelection.select(root:contentRoot,action:action,read:read,check:check).node==selected.node else {
                throw failure("CONTROL_TARGET_CHANGED","当前请求或输入区域已改变，本次未执行。")
            }
        }
        try press(selected.node)
        if action.momentary {return result(performed:true,state:"unknown",confirmation:"delivered")}
        var observed="unknown"
        let observingOwnedStop = action == .dictation && dictationPhase == "up"
        for _ in 0..<(observingOwnedStop ? maximumReleaseObservations:2) {
            settle()
            do {
                if observingOwnedStop {try sameDocument()} else {try sameTarget()}
                let next=try CodexControlSelection.select(root:contentRoot,action:action,read:read,check:check,diagnostics:diagnostics,dictationPhase:dictationPhase)
                if observingOwnedStop {try sameDocument()}
                observed=next.state
                if observed == selected.expectedState || observingOwnedStop && ["idle","finishing"].contains(observed) {
                    return result(performed:true,state:observed,confirmation:"observed")
                }
            } catch let waiting as BridgeError where observingOwnedStop && waiting.code == "CONTROL_NOT_FOUND" {
                // React may briefly remove the recording button while stop is
                // pending. Only its exact owned document/scope is re-read.
                observed="unknown"
            } catch {
                // A delivered AXPress cannot be undone. Do not report a failed
                // action that would invite an automatic retry or a second press.
                return result(performed:true,state:"unknown",confirmation:"delivered")
            }
        }
        return result(performed:true,state:observed,confirmation:"delivered")
    }
}
// Ownership is local to the helper, not a target preference or a public token.
// A late release can never consume a newer physical press's capture.
final class CodexDictationOwnership {
    private var capture: (owner:String,context:CodexControlContext)?
    var activeOwner: String? {capture?.owner}
    static func request(_ command: [String:Any]) throws -> (phase:String,owner:String) {
        guard let phase=command["phase"] as? String,["down","up"].contains(phase),
              let owner=command["owner"] as? String,owner.count == 36,
              let uuid=UUID(uuidString:owner),uuid.uuidString.lowercased() == owner.lowercased() else {
            throw failure("INVALID_CONTROL","听写需要本人按住命令键，松开后结束。")
        }
        return (phase,owner)
    }
    func claim(owner:String,context:CodexControlContext,performed:Bool) -> Bool {
        guard performed,capture == nil else{return false}
        capture=(owner,context);return true
    }
    func take(owner:String) -> CodexControlContext? {
        guard capture?.owner == owner else{return nil}
        let context=capture?.context;capture=nil;return context
    }
    func clear() {capture=nil}
    static func releaseConfirmed(_ result:[String:Any]) -> Bool {
        result["released"] as? Bool == true && ["idle","finishing"].contains(result["observedState"] as? String ?? "unknown")
    }
}
enum CodexControlTargetIdentity {
    static func valid(expected:CodexControlContext,current:CodexControlContext,expectedLaunch:Date?,currentLaunch:Date?,
                      sameWindow:Bool,isForeground:Bool,requiresForeground:Bool) -> Bool {
        guard expected.bundleID == "com.openai.codex",current == expected,sameWindow,
              expectedLaunch == currentLaunch,requiresForeground || expectedLaunch != nil else{return false}
        return !requiresForeground || isForeground
    }
}
enum CodexControls {
    private struct OwnedTarget {
        let process: NSRunningApplication
        let application: AXUIElement
        let window: AXUIElement
        let context: CodexControlContext
        let scope: AXUIElement
        let document: AXUIElement
    }
    private static let dictation=CodexDictationOwnership()
    private static var ownedTarget: OwnedTarget?
    private static let activation=CodexAccessibilityActivation()
    // Retain the process object associated with the one-shot AT request. A
    // reused PID or a different launch date never inherits its readiness.
    private static var activationProcesses=[CodexAccessibilityActivationIdentity:NSRunningApplication]()
    private static func enableManual(_ application:AXUIElement) -> String {
        let status=AXUIElementSetAttributeValue(application,"AXManualAccessibility" as CFString,kCFBooleanTrue)
        switch status {
        case .success:return "requested"
        case .attributeUnsupported,.notImplemented:return "unsupported"
        default:return "failed"
        }
    }
    private static func enableComplete(_ application:AXUIElement) -> String {
        let status=AXUIElementSetAttributeValue(application,"AXEnhancedUserInterface" as CFString,kCFBooleanTrue)
        switch status {
        case .success:return "accepted"
        case .attributeUnsupported,.notImplemented:return "unsupported"
        case .apiDisabled:return "denied"
        default:return "failed"
        }
    }
    private static func retainActivationProcesses() {
        activationProcesses=activationProcesses.filter{!$0.value.isTerminated && $0.value.processIdentifier == $0.key.pid && $0.value.launchDate == $0.key.launch}
        activation.retainOnly(Set(activationProcesses.keys))
    }
    // Proactive public AT opt-in, scoped to a unique installed Codex process.
    // No window/tree inspection, activation, key posting or control press.
    static func prepare() throws -> [String:Any] {
        guard AXIsProcessTrusted() else {
            activationProcesses.removeAll();activation.retainOnly([])
            return ["status":"permission-required"]
        }
        retainActivationProcesses()
        let running=NSRunningApplication.runningApplications(withBundleIdentifier:"com.openai.codex").filter{!$0.isTerminated}
        guard running.count==1,let process=running.first,let launch=process.launchDate else {
            return ["status":running.isEmpty ? "open-app":"ambiguous"]
        }
        let identity=CodexAccessibilityActivationIdentity(pid:process.processIdentifier,launch:launch)
        guard activationProcesses[identity] != nil || activationProcesses.count<CodexAccessibilityActivation.maximumProcesses else{return ["status":"ambiguous"]}
        activationProcesses[identity]=process
        let diagnostics=CodexControlDiagnostics(now:{ProcessInfo.processInfo.systemUptime})
        activation.retryFailedPreparation(identity:identity,now:ProcessInfo.processInfo.systemUptime)
        do {
            try activation.require(identity:identity,now:ProcessInfo.processInfo.systemUptime,diagnostics:diagnostics,activate:{
                func sameProcess() throws {
                    guard !process.isTerminated,let current=NSRunningApplication(processIdentifier:identity.pid),
                          !current.isTerminated,current.bundleIdentifier=="com.openai.codex",current.launchDate==launch else {
                        throw failure("CONTROL_TARGET_CHANGED","Codex 进程已改变。")
                    }
                }
                try sameProcess()
                let application=AXUIElementCreateApplication(identity.pid)
                AXUIElementSetMessagingTimeout(application,0.08)
                _ = enableManual(application)
                try sameProcess()
                let result=enableComplete(application)
                try sameProcess();return result
            })
        } catch let error as BridgeError where ["CONTROL_INITIALIZING","CONTROL_NOT_OPERABLE"].contains(error.code) {
            let accepted=["accepted","unsupported"].contains(diagnostics.activationResponse)
            return ["status":accepted ? (diagnostics.warmupRemainingMs>0 ? "warming":"prepared"):"unavailable"]
        }
        return ["status":"prepared"]
    }
    private static func noCapture(released:Bool=false) -> [String:Any] {
        ["performed":false,"released":released,"observedState":"unknown","confirmation":"not-performed"]
    }
    static func perform(_ command: [String:Any], openModelPicker: (() throws -> Void)? = nil) throws -> [String:Any] {
        let diagnostics=CodexControlDiagnostics(now:{ProcessInfo.processInfo.systemUptime})
        let deadline=diagnostics.started+CodexControlSelection.maximumSeconds
        do {
            guard let name=command["action"] as? String,let action=CodexControlAction(rawValue:name) else {throw failure("INVALID_CONTROL","这个实体命令键操作暂不支持。")}
            let gesture=action == .dictation ? try CodexDictationOwnership.request(command):nil
            let physicalHold: (() throws -> Void)?
            if gesture?.phase=="down" {
                let validate=try CodexPhysicalHoldProof.checker(command)
                physicalHold={
                    do {try validate()}
                    catch {diagnostics.focusAction="cancelled";throw CodexPhysicalHoldProof.released()}
                }
                try physicalHold?()
            } else {physicalHold=nil}
            var releaseTarget: OwnedTarget?
            if let gesture=gesture {
                if gesture.phase == "up" {
                    guard let capture=dictation.take(owner:gesture.owner) else{return noCapture()}
                    releaseTarget=ownedTarget;ownedTarget=nil
                    guard releaseTarget?.context == capture else {throw failure("CONTROL_TARGET_CHANGED","原听写窗口已改变，请在 Codex 中手动结束听写。")}
                } else if dictation.activeOwner != nil {return noCapture()}
            }
            guard AXIsProcessTrusted() else {throw failure("ACCESSIBILITY_REQUIRED","请先允许 NuPhy Lab 使用辅助功能。")}
            let application: AXUIElement,window: AXUIElement,process: NSRunningApplication
            let requiresForeground: Bool
            if let target=releaseTarget {
                // Releasing a capture started by this hold may end it in the
                // background, but never activates or retargets another window.
                application=target.application;window=target.window;process=target.process;requiresForeground=false
            } else {
                let front: NSRunningApplication
                if let current=NSWorkspace.shared.frontmostApplication,current.bundleIdentifier=="com.openai.codex",!current.isTerminated {
                    front=current
                } else if let requireHeld=physicalHold,gesture?.phase=="down",command["activateTarget"] as? Bool==true {
                    let running=NSRunningApplication.runningApplications(withBundleIdentifier:"com.openai.codex").filter{!$0.isTerminated}
                    guard running.count==1,let target=running.first,let launch=target.launchDate else {
                        throw failure("TARGET_NOT_FOREGROUND","请先打开唯一的 Codex 聊天窗口，再按住听写键。")
                    }
                    try CodexForegroundActivation.prepare(requireHeld:requireHeld,sameProcess:{
                        guard !target.isTerminated,let current=NSRunningApplication(processIdentifier:target.processIdentifier),
                              !current.isTerminated,current.bundleIdentifier=="com.openai.codex",current.launchDate==launch else {
                            throw failure("CONTROL_TARGET_CHANGED","原 Codex 进程已改变，本次没有启动听写。")
                        }
                    },isForeground:{
                        let active=NSWorkspace.shared.frontmostApplication
                        return active?.processIdentifier==target.processIdentifier && active?.bundleIdentifier=="com.openai.codex"
                    },allowActivation:true,existingCount:running.count,activate:{target.activate(options:[])},now:{ProcessInfo.processInfo.systemUptime},
                        deadline:deadline,settle:{RunLoop.current.run(until:Date().addingTimeInterval(0.02))})
                    front=target
                } else {throw failure("TARGET_NOT_FOREGROUND","请先把 Codex 切到前台，再按实体命令键。")}
                process=front;requiresForeground=true
                application=AXUIElementCreateApplication(front.processIdentifier)
                AXUIElementSetMessagingTimeout(application,0.08)
                var focused: CFTypeRef?
                guard AXUIElementCopyAttributeValue(application,kAXFocusedWindowAttribute as CFString,&focused) == .success,
                      let focused=focused,CFGetTypeID(focused) == AXUIElementGetTypeID() else {throw failure("CONTROL_NOT_FOUND","无法确认 Codex 当前窗口，请在 Codex 中手动操作。")}
                window=focused as! AXUIElement
            }
            if action == .dictation,process.launchDate == nil {throw failure("CONTROL_TARGET_CHANGED","无法确认原听写进程，请在 Codex 中手动结束听写。")}
            let session=Session(application:application,window:window,pid:process.processIdentifier,
                deadline:deadline,diagnostics:diagnostics,process:process,requiresForeground:requiresForeground,requireHeld:physicalHold)
            let initial=CodexControlContext(bundleID:"com.openai.codex",pid:process.processIdentifier,window:0)
            let result=try CodexControlRunner.run(action:action,initial:initial,root:0,context:session.context,read:session.read,
                press:session.press,now:{ProcessInfo.processInfo.systemUptime},settle:{Thread.sleep(forTimeInterval:0.04)},
                openModelPicker:openModelPicker,cancelMenu:session.cancel,deadline:deadline,diagnostics:diagnostics,
                prepareAccessibility:{
                    guard try session.context() == initial else {throw failure("CONTROL_TARGET_CHANGED","前台窗口已改变，请确认 Codex 当前窗口后重试。")}
                    // Electron's documented AT opt-in. Only a verified physical
                    // request reaches this adapter; no preferences are written.
                    // https://github.com/electron/electron/blob/main/docs/tutorial/accessibility.md
                    return enableManual(application)
                },readApplicationRole:session.applicationRole,readDocumentNode:session.documentNode,dictationPhase:gesture?.phase,
                resolveDictationScope:{document in
                    try session.dictationScope(document:document,ownedScope:releaseTarget?.scope,ownedDocument:releaseTarget?.document)
                },resolveCommandScope:{document in
                    try session.commandScope(document:document,action:action)
                },ensureActionReadiness:gesture?.phase == "up" ? nil:{ready in
                    try physicalHold?()
                    if ready {diagnostics.actionReadiness="ready";diagnostics.warmupRemainingMs=0;return}
                    guard try session.context() == initial,let launch=process.launchDate else {throw failure("CONTROL_TARGET_CHANGED","无法确认 Codex 当前进程，请重新打开聊天输入框。")}
                    let identity=CodexAccessibilityActivationIdentity(pid:process.processIdentifier,launch:launch)
                    retainActivationProcesses()
                    guard activationProcesses[identity] != nil || activationProcesses.count < CodexAccessibilityActivation.maximumProcesses else {throw failure("CONTROL_NOT_OPERABLE","Codex 实例过多，请先关闭多余实例后重新按键。")}
                    activationProcesses[identity]=process
                    try activation.require(identity:identity,
                        now:ProcessInfo.processInfo.systemUptime,diagnostics:diagnostics,activate:{
                            guard try session.context() == initial else {throw failure("CONTROL_TARGET_CHANGED","前台窗口已改变，请重新按实体命令键。")}
                            // Chromium handles this application AT attribute
                            // before its superclass, whose response can still
                            // be unsupported. Request once; never sleep here,
                            // disable another AT, or replay this gesture later.
                            // https://github.com/chromium/chromium/blob/156.0.8078.79/chrome/browser/chrome_browser_application_mac.mm
                            let response=enableComplete(application)
                            guard try session.context() == initial else {throw failure("CONTROL_TARGET_CHANGED","前台窗口已改变，请重新按实体命令键。")}
                            return response
                        })
                })
            if let gesture=gesture,gesture.phase == "down",
               let scope=session.scope,let document=session.document,
               dictation.claim(owner:gesture.owner,context:initial,performed:result["performed"] as? Bool == true) {
                ownedTarget=OwnedTarget(process:process,application:application,window:window,context:initial,scope:scope,document:document)
            }
            return result
        } catch var error as BridgeError {
            error.controlDiagnostic=diagnostics.snapshot
            throw error
        }
    }
    static func finishOwnedDictation() -> Bool {
        guard let owner=dictation.activeOwner else{return true}
        do {return CodexDictationOwnership.releaseConfirmed(try perform(["action":"dictation","phase":"up","owner":owner]))}
        catch {dictation.clear();ownedTarget=nil;return false}
    }
    private final class Session {
        let application: AXUIElement
        let window: AXUIElement
        let pid: pid_t
        let deadline: Double
        let diagnostics: CodexControlDiagnostics
        let process: NSRunningApplication
        let requiresForeground: Bool
        let requireHeld: (() throws -> Void)?
        var elements: [AXUIElement]
        var elementBuckets: [CFHashCode:[Int]]
        private var scopeID: Int?,documentID: Int?,scopeEditableID: Int?
        var scope: AXUIElement? {scopeID.map{elements[$0]}}
        var document: AXUIElement? {documentID.map{elements[$0]}}
        init(application: AXUIElement, window: AXUIElement, pid: pid_t, deadline: Double, diagnostics: CodexControlDiagnostics,
             process: NSRunningApplication, requiresForeground: Bool,requireHeld:(() throws -> Void)?=nil) {
            self.application=application;self.window=window;self.pid=pid;self.deadline=deadline;self.diagnostics=diagnostics
            self.process=process;self.requiresForeground=requiresForeground
            self.requireHeld=requireHeld
            elements=[window]
            elementBuckets=[CFHash(window):[0]]
        }
        func check() throws {
            guard ProcessInfo.processInfo.systemUptime <= deadline else {throw diagnostics.limitError("time")}
        }
        func value(_ element: AXUIElement, _ attribute: String) throws -> CFTypeRef? {
            try check()
            var result: CFTypeRef?
            let status=AXUIElementCopyAttributeValue(element,attribute as CFString,&result)
            if status == .attributeUnsupported || status == .noValue {return nil}
            guard status == .success else {throw failure("CONTROL_READ_FAILED","暂时无法读取目标控件，请在 Codex 中手动操作。")}
            return result
        }
        func applicationRole() throws -> String? {
            // Chromium first enables NativeAPIs when an AT asks the application
            // for AXRole. Descending and reading its web container's AXRole then
            // enables basic WebContents support. No private flag is needed here.
            // https://github.com/chromium/chromium/blob/156.0.8078.79/chrome/browser/chrome_browser_application_mac.mm
            return try value(application,kAXRoleAttribute) as? String
        }
        func context() throws -> CodexControlContext? {
            try check()
            guard !process.isTerminated,process.bundleIdentifier == "com.openai.codex",process.processIdentifier == pid,
                  let current=NSRunningApplication(processIdentifier:pid),!current.isTerminated,
                  let focused=try value(application,kAXFocusedWindowAttribute),CFGetTypeID(focused) == AXUIElementGetTypeID() else{return nil}
            let expected=CodexControlContext(bundleID:"com.openai.codex",pid:pid,window:0)
            let actual=CodexControlContext(bundleID:current.bundleIdentifier ?? "",pid:current.processIdentifier,window:0)
            let front=NSWorkspace.shared.frontmostApplication
            return CodexControlTargetIdentity.valid(expected:expected,current:actual,expectedLaunch:process.launchDate,currentLaunch:current.launchDate,
                sameWindow:CFEqual(focused,window),isForeground:front?.processIdentifier == pid && front?.bundleIdentifier == "com.openai.codex",
                requiresForeground:requiresForeground) ? expected:nil
        }
        func index(_ element: AXUIElement) throws -> Int {
            try check()
            let hash=CFHash(element)
            if let id=elementBuckets[hash]?.first(where:{CFEqual(elements[$0],element)}) {return id}
            guard elements.count < CodexControlSelection.maximumNodes else {throw diagnostics.limitError("nodes")}
            AXUIElementSetMessagingTimeout(element,0.08)
            let id=elements.count
            elements.append(element);elementBuckets[hash,default:[]].append(id);return id
        }
        func read(_ id: Int) throws -> CodexControlNode {
            try readNode(id,documentOnly:false)
        }
        func documentNode(_ id: Int) throws -> CodexControlNode {
            try readNode(id,documentOnly:true)
        }
        func ancestryNode(_ id: Int) throws -> CodexControlNode {
            try readNode(id,documentOnly:true,metadataOnly:true)
        }
        func scopeStructureNode(_ id: Int) throws -> CodexControlNode {
            try readNode(id,documentOnly:true,editableStructure:true)
        }
        func parent(_ id: Int) throws -> Int? {
            try check()
            guard elements.indices.contains(id) else {throw failure("CONTROL_TARGET_CHANGED","输入区域的归属已改变，请重新点击 Codex 输入框。")}
            guard let raw=try value(elements[id],kAXParentAttribute),CFGetTypeID(raw) == AXUIElementGetTypeID() else {return nil}
            let parent=raw as! AXUIElement
            var owner: pid_t=0
            guard AXUIElementGetPid(parent,&owner) == .success,owner == pid else {throw failure("CONTROL_TARGET_CHANGED","输入区域的归属已改变，请重新点击 Codex 输入框。")}
            return try index(parent)
        }
        func focusedElement(in source:AXUIElement?=nil) throws -> Int? {
            guard let raw=try value(source ?? application,kAXFocusedUIElementAttribute),CFGetTypeID(raw) == AXUIElementGetTypeID() else {return nil}
            let focused=raw as! AXUIElement
            var owner: pid_t=0
            guard AXUIElementGetPid(focused,&owner) == .success,owner == pid else {return nil}
            return try index(focused)
        }
        func documentFocusedElement(_ document:Int) throws -> Int? {
            guard try context() != nil,elements.indices.contains(document) else {throw failure("CONTROL_TARGET_CHANGED","Codex 当前窗口已改变，请重新点击聊天输入框。")}
            let node=try ancestryNode(document)
            guard node.role == "AXWebArea",CodexControlSelection.mainWebArea(node.url) else {throw failure("CONTROL_TARGET_CHANGED","Codex 当前文档已改变，请重新点击聊天输入框。")}
            // Standard Chromium BrowserAccessibilityCocoa focus getter:
            // https://github.com/chromium/chromium/blob/156.0.8078.79/ui/accessibility/platform/browser_accessibility_cocoa.mm
            return try focusedElement(in:elements[document])
        }
        func dictationScope(document foundDocument: Int,ownedScope: AXUIElement?,ownedDocument: AXUIElement?) throws -> Int {
            guard try context() != nil else {throw failure("CONTROL_TARGET_CHANGED","原听写窗口已改变，请在 Codex 中手动结束听写。")}
            let chosen: Int
            if let ownedScope=ownedScope,let ownedDocument=ownedDocument {
                diagnostics.focusSource="owned";diagnostics.focusStage="scope-rejected"
                guard CFEqual(elements[foundDocument],ownedDocument) else {throw failure("CONTROL_TARGET_CHANGED","原听写文档已改变，请在 Codex 中手动结束听写。")}
                chosen=try index(ownedScope)
                _ = try CodexComposerSelection.ancestry(from:chosen,through:foundDocument,window:0,
                    read:ancestryNode,parent:parent,check:check,diagnostics:diagnostics)
                diagnostics.focusStage="ready"
            } else {
                let selected:CodexComposerScope
                do {
                    selected=try CodexComposerSelection.select(document:foundDocument,window:0,focused:focusedElement(),
                        read:read,parent:parent,check:check,diagnostics:diagnostics,metadata:ancestryNode,structure:scopeStructureNode,
                        documentFocused:{try self.documentFocusedElement(foundDocument)})
                } catch let error as BridgeError where error.code=="CONTROL_FOCUS_REQUIRED" {
                    guard let requireHeld=requireHeld else {throw CodexPhysicalHoldProof.released()}
                    selected=try CodexComposerSelection.focusAutomatically(document:foundDocument,window:0,read:read,
                        metadata:ancestryNode,structure:scopeStructureNode,parent:parent,check:check,diagnostics:diagnostics,
                        requireHeld:requireHeld,sameTarget:{try self.sameDocument(foundDocument)},canFocus:canFocus,
                        focus:{try self.focus($0,document:foundDocument)},focused:{try self.focusedElement()},
                        documentFocused:{try self.documentFocusedElement(foundDocument)},settle:{Thread.sleep(forTimeInterval:0.02)})
                }
                chosen=selected.node;scopeEditableID=selected.editable
            }
            scopeID=chosen;documentID=foundDocument
            diagnostics.scopeKind=ownedScope == nil ? "focused-input":"owned-input"
            return chosen
        }
        func commandScope(document:Int,action:CodexControlAction) throws -> Int {
            try sameDocument(document)
            if action == .sendPrompt {
                let selected=try CodexComposerSelection.select(document:document,window:0,focused:focusedElement(),read:read,
                    parent:parent,check:check,diagnostics:diagnostics,metadata:ancestryNode,structure:scopeStructureNode,
                    documentFocused:{try self.documentFocusedElement(document)})
                scopeID=selected.node;scopeEditableID=selected.editable;documentID=document
                return selected.node
            }
            return try CodexApprovalSelection.scope(document:document,read:read,parent:parent,check:check)
        }
        func sameDocument(_ document:Int) throws {
            guard try context() != nil else {throw failure("CONTROL_TARGET_CHANGED","Codex 当前窗口已改变，本次没有启动听写。")}
            let node=try ancestryNode(document)
            guard node.role=="AXWebArea",CodexControlSelection.mainWebArea(node.url) else {throw failure("CONTROL_TARGET_CHANGED","Codex 当前文档已改变，本次没有启动听写。")}
        }
        func canFocus(_ editable:Int) throws -> Bool {
            try check()
            guard elements.indices.contains(editable),try ancestryNode(editable).role=="AXTextArea",
                  (try value(elements[editable],kAXEnabledAttribute) as? NSNumber)?.boolValue==true else{return false}
            var settable=DarwinBoolean(false)
            return AXUIElementIsAttributeSettable(elements[editable],kAXFocusedAttribute as CFString,&settable) == .success && settable.boolValue
        }
        func focus(_ editable:Int,document:Int) throws {
            try requireHeld?();try sameDocument(document)
            _ = try CodexComposerSelection.ancestry(from:editable,through:document,window:0,read:ancestryNode,parent:parent,check:check,diagnostics:diagnostics)
            guard try canFocus(editable) else {throw failure("CONTROL_FOCUS_REQUIRED","当前聊天输入框暂时无法聚焦。")}
            try requireHeld?();try sameDocument(document);try check()
            guard AXUIElementSetAttributeValue(elements[editable],kAXFocusedAttribute as CFString,kCFBooleanTrue) == .success else {
                throw failure("CONTROL_FOCUS_REQUIRED","当前聊天输入框未接受聚焦，本次没有启动听写。")
            }
            try requireHeld?();try sameDocument(document)
        }
        func validateScope() throws {
            guard let scopeID=scopeID,let documentID=documentID else {return}
            let doc=try documentNode(documentID)
            guard doc.role == "AXWebArea",CodexControlSelection.mainWebArea(doc.url) else {throw failure("CONTROL_TARGET_CHANGED","原听写文档已改变，请在 Codex 中手动结束听写。")}
            _ = try CodexComposerSelection.ancestry(from:scopeID,through:documentID,window:0,
                read:ancestryNode,parent:parent,check:check,diagnostics:diagnostics)
            if requiresForeground {
                diagnostics.focusStage="scope-rejected"
                guard let expectedEditable=scopeEditableID,
                      try CodexComposerSelection.uniqueEditable(root:scopeID,expected:expectedEditable,read:scopeStructureNode,check:check,diagnostics:diagnostics) else {
                    throw failure("CONTROL_FOCUS_REQUIRED","输入区域已改变，请重新点击 Codex 聊天输入框，再按住听写键。")
                }
                let chain=try CodexComposerSelection.focusedChain(document:documentID,window:0,focused:focusedElement(),
                    read:ancestryNode,parent:parent,check:check,diagnostics:diagnostics,
                    documentFocused:{try self.documentFocusedElement(documentID)})
                diagnostics.focusStage="scope-rejected"
                guard chain.contains(scopeID),chain.contains(expectedEditable) else {
                    throw failure("CONTROL_FOCUS_REQUIRED","输入焦点已改变，请重新点击 Codex 聊天输入框，再按住听写键。")
                }
                diagnostics.focusStage="ready"
            }
        }
        private func readNode(_ id: Int,documentOnly:Bool,metadataOnly:Bool=false,editableStructure:Bool=false) throws -> CodexControlNode {
            try check()
            guard elements.indices.contains(id) else {throw failure("CONTROL_READ_FAILED","暂时无法读取目标控件，请在 Codex 中手动操作。")}
            let element=elements[id]
            AXUIElementSetMessagingTimeout(element,0.08)
            guard let role=try value(element,kAXRoleAttribute) as? String else {throw failure("CONTROL_READ_FAILED","暂时无法读取目标控件，请在 Codex 中手动操作。")}
            var node=CodexControlNode(role:role)
            if role == "AXWebArea" {
                let raw=try value(element,kAXURLAttribute)
                node.url=(raw as? URL) ?? (raw as? String).flatMap{URL(string:$0)}
                if !CodexControlSelection.mainWebArea(node.url) || (documentOnly && !editableStructure) {return node}
            }
            var owner: pid_t=0
            guard AXUIElementGetPid(element,&owner) == .success,owner == pid else {throw failure("CONTROL_TARGET_CHANGED","目标控件已改变，请在 Codex 中确认后重试。")}
            if metadataOnly {return node}
            if CodexControlSelection.textRoles.contains(role) && !(editableStructure && CodexComposerSelection.editableRoles.contains(role)) {return node}
            if !documentOnly && CodexControlSelection.controlRoles.contains(role) {
                // Never read AXValue, editable text, static text or window
                // titles. Unmatched control labels are never returned/logged.
                func label(_ attribute: String) throws -> String? {
                    guard let string=try value(element,attribute) as? String,string.utf8.count <= 160 else{return nil}
                    return string
                }
                node.title=try label(kAXTitleAttribute);node.description=try label(kAXDescriptionAttribute)
                if role == "AXButton" {node.help=try label(kAXHelpAttribute)}
                node.enabled=(try value(element,kAXEnabledAttribute) as? NSNumber)?.boolValue == true
            }
            if !documentOnly && (CodexControlSelection.controlRoles.contains(role) || role == "AXMenu") {
                var names: CFArray?
                try check()
                let status=AXUIElementCopyActionNames(element,&names)
                guard status == .success || status == .actionUnsupported || status == .attributeUnsupported else {throw failure("CONTROL_READ_FAILED","暂时无法读取目标控件，请在 Codex 中手动操作。")}
                if let names=names as? [String] {
                    guard names.count <= 32 else {throw diagnostics.limitError("children")}
                    node.actions=names.filter{[kAXPressAction,kAXCancelAction].contains($0)}
                }
            }
            let children:[AXUIElement]=try CodexControlChildren.read(count:{attribute in
                var count:CFIndex=0
                let status=AXUIElementGetAttributeValueCount(element,attribute as CFString,&count)
                return (status,count)
            },values:{attribute,count in
                var values:CFArray?
                let status=AXUIElementCopyAttributeValues(element,attribute as CFString,0,count,&values)
                return (status,values as? [AXUIElement])
            },check:check,diagnostics:diagnostics)
            node.children=try children.map{try index($0)}
            return node
        }
        func press(_ id: Int) throws {
            try requireHeld?()
            guard try context() != nil,elements.indices.contains(id) else {throw failure("CONTROL_TARGET_CHANGED","前台窗口已改变，请确认 Codex 当前窗口后重试。")}
            try validateScope()
            try requireHeld?();try check()
            guard AXUIElementPerformAction(elements[id],kAXPressAction as CFString) == .success else {throw failure("CONTROL_PRESS_FAILED","目标控件未接受操作，请在 Codex 中手动检查。")}
        }
        func cancel(_ id: Int) throws -> Bool {
            guard try context() != nil else{return false}
            let node=try read(id)
            guard node.role == "AXMenu",node.actions.contains(kAXCancelAction) else{return false}
            try check()
            return AXUIElementPerformAction(elements[id],kAXCancelAction as CFString) == .success
        }
    }
}
// END CODEX CONTROLS

final class KeyHooks {
    private struct HeldShortcut {
        let code: CGKeyCode
        let flags: CGEventFlags
        let pid: pid_t
        let globalRelease: [CGEvent]?
    }
    private var heldShortcut: HeldShortcut?
    private var releaseTimer: DispatchWorkItem?
    @discardableResult func releaseShortcut() -> Bool {
        releaseTimer?.cancel(); releaseTimer = nil
        guard let held = heldShortcut else { return false }
        heldShortcut = nil
        if let events = held.globalRelease {
            for event in events { event.post(tap:.cghidEventTap) }
        } else if let up = CGEvent(keyboardEventSource: nil, virtualKey: held.code, keyDown: false) {
            up.flags = held.flags
            // Finish only in the original app, even when the user changed focus.
            up.postToPid(held.pid)
        }
        return true
    }
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var bindings = [KeyBinding]()
    // Only the agreed Ctrl+Option+1…6 and Ctrl+Option+N combinations.
    // Arrow keys belong to the editor's focused game view, never a global tap.
    static let allowedMonitorCodes: Set<Int> = [18,19,20,21,23,22,45]
    static let modifierMask: CGEventFlags = [.maskCommand, .maskShift, .maskAlternate, .maskControl]
    static func flags(_ names: Any?) throws -> CGEventFlags {
        guard names == nil || names is [String] else { throw failure("INVALID_MODIFIERS", "modifiers must be an array of command, shift, option, control or fn.") }
        var result: CGEventFlags = []
        for name in names as? [String] ?? [] {
            switch name.lowercased() {
            case "command", "cmd": result.insert(.maskCommand)
            case "shift": result.insert(.maskShift)
            case "option", "alt": result.insert(.maskAlternate)
            case "control", "ctrl": result.insert(.maskControl)
            case "fn": result.insert(.maskSecondaryFn)
            default: throw failure("INVALID_MODIFIERS", "Unknown modifier: \(name)")
            }
        }
        return result
    }
    func stop() {
        if let tap = tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil; source = nil; bindings = []
    }
    func configure(_ command: [String: Any]) throws -> [String: Any] {
        if command["enabled"] as? Bool == false { stop(); return ["enabled": false] }
        let defaultBindings: [[String: Any]] = [18,19,20,21,23,22].enumerated().map {
            ["name": "slot-\($0.offset)", "keyCode": $0.element, "modifiers": ["control", "option"], "suppress": false]
        } + [["name": "newTask", "keyCode": 45, "modifiers": ["control", "option"], "suppress": false]]
        let raw = command["bindings"] as? [[String: Any]] ?? defaultBindings
        guard !raw.isEmpty, raw.count <= 7 else { throw failure("INVALID_BINDINGS", "At most seven agreed Control+Option bindings are supported.") }
        var configured = [KeyBinding]()
        for binding in raw {
            guard let code = binding["keyCode"] as? Int, Self.allowedMonitorCodes.contains(code),
                  let name = binding["name"] as? String, !name.isEmpty, name.count <= 80 else {
                throw failure("INVALID_BINDING", "A binding requires name and a macOS keyCode for 1–6 or N.")
            }
            let flags = try Self.flags(binding["modifiers"])
            guard flags == [.maskControl, .maskAlternate] else {
                throw failure("INVALID_BINDING", "Global monitoring is limited to Control+Option+1–6 / N; bare typing keys are forbidden.")
            }
            guard !configured.contains(where: { $0.code == code && $0.flags == flags }) else {
                throw failure("DUPLICATE_BINDING", "Two bindings have the same key and modifiers.")
            }
            configured.append(KeyBinding(name: name, code: code, flags: flags, suppress: binding["suppress"] as? Bool ?? false))
        }
        stop()
        let context = Unmanaged.passUnretained(self).toOpaque()
        let mask = (CGEventMask(1) << CGEventType.keyDown.rawValue) | (CGEventMask(1) << CGEventType.keyUp.rawValue)
        guard let newTap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                             options: configured.contains(where: { $0.suppress }) ? .defaultTap : .listenOnly,
                                             eventsOfInterest: mask, callback: { _, type, event, context in
            guard let context = context else { return Unmanaged.passUnretained(event) }
            return Unmanaged<KeyHooks>.fromOpaque(context).takeUnretainedValue().handle(type, event)
        }, userInfo: context) else {
            throw failure("INPUT_MONITORING_REQUIRED", "macOS denied the key monitor. Enable Input Monitoring for the parent application; suppression may also require Accessibility.")
        }
        bindings = configured; tap = newTap
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, newTap, 0)
        if let source = source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
        CGEvent.tapEnable(tap: newTap, enable: true)
        return ["enabled": true, "bindingCount": bindings.count, "ordinaryTypingRecorded": false]
    }
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let flags = event.flags.intersection(Self.modifierMask)
        guard let binding = bindings.first(where: { $0.code == code && $0.flags == flags }) else {
            return Unmanaged.passUnretained(event)
        }
        if type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
            if code == 45 { emit(["event": "shortcut", "action": "newTask"]) }
            else if let index = [18,19,20,21,23,22].firstIndex(of: code) {
                emit(["event": "shortcut", "action": "slot", "index": index])
            }
        }
        return binding.suppress ? nil : Unmanaged.passUnretained(event)
    }
    func shortcut(_ command: [String: Any]) throws -> [String: Any] {
        let phase = command["phase"] as? String ?? "tap"
        guard ["tap", "down", "up"].contains(phase) else { throw failure("INVALID_SHORTCUT", "Invalid shortcut phase.") }
        if phase == "up" { return ["released": releaseShortcut()] }
        if command["action"] as? String == "task" {
            releaseShortcut()
            guard let threadID = command["threadId"] as? String, (1...160).contains(threadID.count),
                  threadID.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-").contains($0) }),
                  let url = URL(string: "codex://threads/\(threadID)") else {
                throw failure("INVALID_TASK", "threadId must contain only letters, digits, underscores and hyphens.")
            }
            let accepted = TaskOpenDiagnostics.deliver(url:url,threadId:threadID,diagnosticId:command["diagnosticId"] as? String,
                handler:{ url in
                    let applicationURL = NSWorkspace.shared.urlForApplication(toOpen:url)
                    let bundle = applicationURL.flatMap { Bundle(url:$0) }
                    return TaskOpenHandlerSnapshot(available:applicationURL != nil,bundleId:bundle?.bundleIdentifier,
                        version:bundle?.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String,
                        build:bundle?.object(forInfoDictionaryKey:"CFBundleVersion") as? String)
                },open:{ NSWorkspace.shared.open($0) },now:{ Date().timeIntervalSince1970 * 1000 },report:emit)
            guard accepted else { throw failure("TASK_OPEN_FAILED", "macOS could not open the Codex task URL.") }
            return ["opened": true, "threadId": threadID]
        }
        guard let code = command["keyCode"] as? Int, (0...127).contains(code) else {
            throw failure("INVALID_SHORTCUT", "shortcut requires a macOS virtual keyCode from 0 to 127.")
        }
        let flags = try Self.flags(command["modifiers"])
        let target = command["target"] as? String ?? "com.openai.codex"
        guard target == "com.openai.codex" else { throw failure("INVALID_TARGET", "Shortcut delivery is limited to the Codex application.") }
        if command["activateTarget"] as? Bool == true,
           NSWorkspace.shared.frontmostApplication?.bundleIdentifier != target {
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: target).first else {
                throw failure("TARGET_NOT_RUNNING", "Open Codex before sending a shortcut.")
            }
            app.activate(options: [])
            let deadline = ProcessInfo.processInfo.systemUptime + 1.0
            while NSWorkspace.shared.frontmostApplication?.bundleIdentifier != target && ProcessInfo.processInfo.systemUptime < deadline { pump(0.02) }
        }
        guard let targetApp = NSWorkspace.shared.frontmostApplication, targetApp.bundleIdentifier == target else {
            throw failure("TARGET_NOT_FRONTMOST", "Codex did not become the foreground application; no shortcut was sent.")
        }
        if command["expectedPID"] != nil || command["expectedLaunchMs"] != nil {
            guard let pid=command["expectedPID"] as? Int,let launch=command["expectedLaunchMs"] as? Double,
                  targetApp.processIdentifier==Int32(pid),let actual=targetApp.launchDate,
                  abs(actual.timeIntervalSince1970*1000-launch)<1,!targetApp.isTerminated else {
                throw failure("CONTROL_TARGET_CHANGED","Codex 已重新打开，请松开按键后重试。")
            }
        }
        guard IOHIDCheckAccess(kIOHIDRequestTypePostEvent) == kIOHIDAccessTypeGranted else { throw failure("ACCESSIBILITY_REQUIRED", "Enable Accessibility for the parent application to send shortcuts.") }
        releaseShortcut()
        if let delivery = command["delivery"] as? String, ["globalHold","globalTap"].contains(delivery) {
            guard phase == (delivery == "globalHold" ? "down" : "tap") else { throw failure("INVALID_SHORTCUT", "Invalid global dictation gesture.") }
            let modifierOnly = command["modifierOnly"] as? Bool == true
            guard !modifierOnly || !flags.isEmpty else { throw failure("INVALID_SHORTCUT", "A modifier hold requires at least one modifier.") }
            let heldFlags = CGEventSource.flagsState(.combinedSessionState).intersection([.maskControl,.maskShift,.maskAlternate,.maskCommand,.maskSecondaryFn])
            let chord = ShortcutChord(code:CGKeyCode(code),flags:flags,modifierOnly:modifierOnly,alreadyHeld:heldFlags)
            let source = CGEventSource(stateID:.privateState)
            func events(_ steps:[ShortcutChord.Step]) throws -> [CGEvent] {
                try steps.map { step in
                    guard let event = CGEvent(keyboardEventSource:source,virtualKey:step.code,keyDown:step.type != .keyUp) else {
                        throw failure("SHORTCUT_FAILED", "macOS could not construct the dictation gesture.")
                    }
                    event.type=step.type; event.flags=step.flags
                    return event
                }
            }
            // Allocate the entire release before posting any part of the press.
            let down = try events(chord.down), up = try events(chord.up)
            if delivery == "globalHold" {
                heldShortcut = HeldShortcut(code:CGKeyCode(code),flags:flags,pid:targetApp.processIdentifier,globalRelease:up)
                for event in down { event.post(tap:.cghidEventTap) }
                let timer = DispatchWorkItem { [weak self] in self?.releaseShortcut() }
                releaseTimer=timer; DispatchQueue.main.asyncAfter(deadline:.now()+120,execute:timer)
            } else {
                for event in down + up { event.post(tap:.cghidEventTap) }
            }
            return ["sent":true,"keyCode":code,"phase":phase,"delivery":delivery]
        }
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: false) else {
            throw failure("SHORTCUT_FAILED", "macOS could not construct the shortcut events.")
        }
        down.flags = flags; up.flags = flags
        down.post(tap: .cgSessionEventTap)
        if phase == "down", let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier {
            heldShortcut = HeldShortcut(code:CGKeyCode(code),flags:flags,pid:pid,globalRelease:nil)
            let timer = DispatchWorkItem { [weak self] in self?.releaseShortcut() }
            releaseTimer = timer
            DispatchQueue.main.asyncAfter(deadline: .now()+120, execute: timer)
        } else { up.post(tap: .cgSessionEventTap) }
        return ["sent": true, "keyCode": code, "phase": phase]
    }
}

// An explicit lighting trigger is separate from the fixed Codex shortcuts.
// This observer emits only the selected physical key code, never text or other
// keystrokes, and cannot suppress or replace the original keyboard event.
final class TriggerHooks {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var keyCode: Int?
    private var typingCodes = Set<Int>()
    private let physicalRow = LightingFunctionRow()
    private let rowPresses = LightingRowPresses()
    private let isoPresses = LightingRowPresses(tolerance: 0.009)
    // Match two differently represented events only at their actual press times.
    private let searchAliases = LightingRowPresses(tolerance: 0.004)
    // Single-key triggers use the same positions as shared/trigger-keys.json.
    static let allowedCodes: Set<Int> = [
        0,1,2,3,4,5,6,7,8,9,11,12,13,14,15,16,17,18,19,20,21,22,23,24,
        25,26,27,28,29,30,31,32,33,34,35,36,37,38,39,40,41,42,43,44,
        45,46,47,48,49,50,51,53,96,97,98,99,100,101,103,109,111,
        114,115,116,117,118,119,120,121,122,123,124,125,126
    ]
    static func requestedCode(_ command: [String: Any]) throws -> Int? {
        guard let enabledValue = command["enabled"] as? NSNumber,
              CFGetTypeID(enabledValue) == CFBooleanGetTypeID() else {
            throw failure("INVALID_TRIGGER_MONITOR", "triggerMonitor requires enabled: true or false.")
        }
        if !enabledValue.boolValue { return nil }
        guard let number = command["keyCode"] as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue == Double(number.intValue),
              Self.allowedCodes.contains(number.intValue) else {
            throw failure("INVALID_TRIGGER_KEY", "Choose one supported physical keyboard key for the lighting trigger.")
        }
        guard command["suppress"] == nil, command["modifiers"] == nil else {
            throw failure("INVALID_TRIGGER_MONITOR", "The lighting trigger observes one unmodified key and cannot suppress input.")
        }
        return number.intValue
    }
    static func shouldTrigger(type: CGEventType, code: Int, flags: CGEventFlags,
                              autorepeat: Int64, configuredCode: Int?) -> Bool {
        type == .keyDown && configuredCode == code && autorepeat == 0 &&
            flags.intersection(KeyHooks.modifierMask).isEmpty
    }
    static let modifierDeviceMasks: [Int:UInt64] = [
        // Device-specific flags from the SDK's IOLLEvent.h distinguish two
        // simultaneously held left/right modifiers without treating releases
        // as fresh presses. Fn has one aggregate modifier bit.
        59:0x1,56:0x2,60:0x4,55:0x8,54:0x10,58:0x20,61:0x40,62:0x2000,
        63:CGEventFlags.maskSecondaryFn.rawValue
    ]
    static var allowedTypingCodes: Set<Int> {
        // The typing request lists positions on the current layout. These
        // additional ANSI keypad positions are used by Aurora on full-size boards.
        let keypad: Set<Int> = [0x41, 0x43, 0x45, 0x47, 0x4B, 0x4C, 0x4E,
                                0x52, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5B, 0x5C]
        let regional: Set<Int> = [0x0a,0x5d,0x5e] // ISO section, JIS yen and ro
        return allowedCodes.union(modifierDeviceMasks.keys).union([57,105,107,113,LightingFunctionRow.calculatorPosition])
            .union(keypad).union(regional).union(LightingFunctionRow.jisPositions.keys)
    }
    static func requestedTypingCodes(_ command: [String:Any]) throws -> Set<Int> {
        let allowed = Self.allowedTypingCodes
        guard let enabled = command["enabled"] as? NSNumber,
              CFGetTypeID(enabled) == CFBooleanGetTypeID(), enabled.boolValue,
              command["mode"] as? String == "typing",
              command["keyCode"] == nil, command["modifiers"] == nil, command["suppress"] == nil,
              let raw = command["keyCodes"] as? [NSNumber], !raw.isEmpty, raw.count <= allowed.count else {
            throw failure("INVALID_TRIGGER_MONITOR", "Typing lighting requires an explicit supported key-position list and cannot suppress input.")
        }
        var codes = Set<Int>()
        for value in raw {
            guard CFGetTypeID(value) != CFBooleanGetTypeID(), value.doubleValue == Double(value.intValue),
                  allowed.contains(value.intValue), codes.insert(value.intValue).inserted else {
                throw failure("INVALID_TRIGGER_KEY", "Typing lighting key positions must be unique supported key codes.")
            }
        }
        return codes
    }
    static func shouldTriggerTyping(type: CGEventType, code: Int, flags: CGEventFlags,
                                    autorepeat: Int64, configured: Set<Int>, synthetic: Bool = false) -> Bool {
        guard !synthetic, code != LightingFunctionRow.calculatorPosition, LightingFunctionRow.jisPositions[code] == nil, configured.contains(code) else { return false }
        if type == .flagsChanged {
            if code == 57 { return true } // Caps Lock toggles on each physical press.
            guard let mask = modifierDeviceMasks[code] else { return false }
            return flags.rawValue & mask != 0
        }
        return type == .keyDown && autorepeat == 0 && modifierDeviceMasks[code] == nil && code != 57
    }
    func stop() {
        if let tap = tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let source = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        physicalRow.stop()
        rowPresses.clear()
        isoPresses.clear()
        searchAliases.clear()
        tap = nil; source = nil; keyCode = nil; typingCodes.removeAll()
    }
    func configure(_ command: [String: Any], keyMap: () -> [String:Any]?) throws -> [String: Any] {
        let typing = command["mode"] as? String == "typing"
        if let enabled = command["enabled"] as? NSNumber,
           CFGetTypeID(enabled) == CFBooleanGetTypeID(), !enabled.boolValue {
            stop(); return ["enabled":false,"ordinaryTypingRecorded":false,"recordsText":false]
        }
        let requestedTyping = typing ? try Self.requestedTypingCodes(command) : []
        let requestedCode = typing ? nil : try Self.requestedCode(command)
        stop()
        guard requestedCode != nil || !requestedTyping.isEmpty else {
            return ["enabled": false, "ordinaryTypingRecorded": false]
        }
        // Keep the original listen-only session monitor. A narrow HID supplement
        // can still see physical F keys when macOS or another shortcut consumes them.
        let context = Unmanaged.passUnretained(self).toOpaque()
        let mask = (CGEventMask(1) << CGEventType.keyDown.rawValue) |
            (typing ? CGEventMask(1) << CGEventType.flagsChanged.rawValue : 0)
        guard let newTap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                             options: .listenOnly, eventsOfInterest: mask,
                                             callback: { _, type, event, context in
            if let context = context {
                Unmanaged<TriggerHooks>.fromOpaque(context).takeUnretainedValue().handle(type, event)
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: context) else {
            throw failure("INPUT_MONITORING_REQUIRED", "macOS denied the lighting trigger observer. Input Monitoring permission is required for the parent application.")
        }
        guard let newSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, newTap, 0) else {
            CFMachPortInvalidate(newTap)
            throw failure("TRIGGER_MONITOR_FAILED", "macOS could not attach the lighting trigger observer.")
        }
        let watched = requestedCode.map { Set([$0]) } ?? requestedTyping
        let observesRow = (!watched.isDisjoint(with: LightingFunctionRow.keyCodes) || watched.contains(LightingFunctionRow.calculatorPosition)
            || !watched.isDisjoint(with:LightingFunctionRow.jisPositions.keys) || !watched.isDisjoint(with:LightingFunctionRow.isoPositions.keys))
            && IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
        let calibration = observesRow ? keyMap() : nil
        keyCode = requestedCode; typingCodes = requestedTyping; tap = newTap; source = newSource
        CFRunLoopAddSource(CFRunLoopGetMain(), newSource, .commonModes)
        CGEvent.tapEnable(tap: newTap, enable: true)
        if observesRow {
            physicalRow.start(keyMap:calibration, factorySearch: typing && requestedTyping.contains(118)) { [weak self] code in
                guard let self else { return }
                if let search = self.physicalRow.lastPressFactorySearch {
                    guard self.typingCodes.contains(118), self.searchAliases.replaceFactoryAliases(search) else { return }
                    emit(["event":"triggerKey", "keyCode":code])
                    return
                }
                let time = self.physicalRow.lastPressUptime ?? ProcessInfo.processInfo.systemUptime
                let alias = self.physicalRow.lastKeyboardAlias
                let flags = CGEventSource.flagsState(.combinedSessionState)
                let shouldEmit: Bool
                if LightingFunctionRow.isoPositions[code] != nil, let alias {
                    // Pair by the session key only. Adjacent presses on the
                    // two swapped keys must keep their own physical origins.
                    shouldEmit = self.isoPresses.physical(code:alias, alias:nil, time:time)
                } else {
                    shouldEmit = self.rowPresses.physical(code:code, alias:alias, time:time)
                }
                if shouldEmit,
                   Self.acceptsPhysicalRow(code:code, shared:self.physicalRow.lastPressShared, flags:flags,
                                           typing:self.typingCodes, single:self.keyCode) {
                    emit(["event":"triggerKey", "keyCode":code])
                }
            }
        }
        return ["enabled": true, "ordinaryTypingRecorded": false, "recordsText":false,
                "mode":typing ? "typing":"single", "keyCount":typing ? requestedTyping.count:1]
    }
    private func handle(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        if !typingCodes.isEmpty {
            if Self.shouldTriggerTyping(type:type,code:code,flags:event.flags,
                autorepeat:event.getIntegerValueField(.keyboardEventAutorepeat),configured:typingCodes,
                synthetic:event.getIntegerValueField(.eventSourceUnixProcessID)>0) {
                deliverKey(code, event)
            }
            return
        }
        if Self.shouldTrigger(type: type, code: code, flags: event.flags,
                              autorepeat: event.getIntegerValueField(.keyboardEventAutorepeat),
                              configuredCode: keyCode) {
            deliverKey(code, event)
        }
    }

    static func acceptsPhysicalRow(code: Int, shared: Bool, flags: CGEventFlags,
                                   typing: Set<Int>, single: Int?) -> Bool {
        typing.contains(code) || (!shared && single == code && flags.intersection(KeyHooks.modifierMask).isEmpty)
    }

    private func deliverKey(_ code: Int, _ event: CGEvent) {
        let send = { emit(["event":"triggerKey", "keyCode":code]) }
        if physicalRow.isoEnabled && LightingFunctionRow.isoPositions[code] != nil {
            guard !IsSecureEventInputEnabled() else { isoPresses.clear(); return }
            isoPresses.session(code:code, time:LightingFunctionRow.sessionUptime(event.timestamp), waitForHID:true) {
                if !IsSecureEventInputEnabled() { send() }
            }
            return
        }
        if !typingCodes.isEmpty && physicalRow.factorySearchEnabled &&
            (code == 55 || code == 49) {
            guard !IsSecureEventInputEnabled() else { searchAliases.clear(); return }
            searchAliases.session(code:code, time:Double(event.timestamp) / 1_000_000_000, waitForHID:true) {
                if !IsSecureEventInputEnabled() { send() }
            }
            return
        }
        guard physicalRow.isRunning, LightingFunctionRow.keyCodes.contains(code) || [105,107,113].contains(code) else {
            send(); return
        }
        rowPresses.session(code:code, time:Double(event.timestamp) / 1_000_000_000,
                           waitForHID:keyCode == code && physicalRow.mayShare(code), deliver:send)
    }
}

final class JSONServer {
    let device: Air75Device
    let adaptation: KeyAdaptation
    let keys = KeyHooks()
    let trigger = TriggerHooks()
    let bluetooth = BluetoothKeyboard()
    private var pending = [[String: Any]]()
    private var processing = false
    private var stopping = false
    private var inputEnded = false
    private var finishing = false
    init(device: Air75Device) {
        self.device = device
        adaptation = KeyAdaptation(journal:device.systemKeyMappingURL)
        do { _ = try adaptation.restore() } catch { diagnostic("Pending key restore: \(error)") }
    }
    func enqueue(_ command: [String: Any]) {
        if stopping { return }
        // Bound the queue rather than letting an animation create minutes of lag.
        if pending.count >= 8 {
            emit(["id": command["id"] ?? NSNull(), "ok": false,
                  "error": failure("BACKPRESSURE", "Wait for each paint response before sending the next frame.").json])
            return
        }
        pending.append(command)
        drain()
    }
    private func drain() {
        guard !processing else { return }
        processing = true
        while !pending.isEmpty && !stopping {
            let command = pending.removeFirst()
            let id = command["id"] ?? NSNull()
            do { emit(["id": id, "ok": true, "result": try execute(command)]) }
            catch let error as BridgeError { emit(["id": id, "ok": false, "error": error.json]) }
            catch { emit(["id": id, "ok": false, "error": failure("INTERNAL_ERROR", error.localizedDescription).json]) }
        }
        processing = false
        if stopping || inputEnded { finishShutdown() }
    }
    private func expectedLightingProfile(_ command: [String:Any]) throws -> UInt8? {
        guard let raw = command["expectedProfile"] else { return nil }
        guard let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
              value.doubleValue == 0 || value.doubleValue == 1 else { throw failure("INVALID_PROFILE", "expectedProfile must be 0 or 1.") }
        return UInt8(value.intValue)
    }
    private func execute(_ command: [String: Any]) throws -> [String: Any] {
        guard let op = command["op"] as? String else { throw failure("INVALID_REQUEST", "Every line must include op and an id.") }
        switch op {
        case "connect": return try device.connect()
        case "status": return try device.status()
        case "permissions": return permissionSnapshot()
        case "bluetoothDevices": return bluetooth.snapshot()
        case "openPermissionSettings": return try openPermissionSettings(command["permission"])
        case "arm": return try device.arm()
        case "armConnectionWake":
            let expected = try expectedLightingProfile(command)
            return try device.armConnectionWake(expectedProfile:expected)
        case "readBoardSleep": return try device.readBoardSleep()
        case "acquireBoardSleepLease":
            let expected = try expectedLightingProfile(command)
            return try device.acquireBoardSleepLease(expectedProfile:expected)
        case "releaseBoardSleepLease": return try device.releaseBoardSleepLease()
        case "paint": return try device.paint(parseColors(command["colors"], count: device.model.canvasCount), verify: command["verify"] as? Bool ?? false)
        case "readColors": return ["colors": hexColors(try device.readRGB()), "ledCount": device.ledCount,
                                   "customColorScale": device.customColorScale]
        case "nativeLighting": return try device.nativeLighting(command)
        case "readKeymap": return try device.readKeymap()
        case "prepareFunctionKey": return try device.prepareFunctionKey(command["keys"] as? [String] ?? ["F4"])
        case "restoreFunctionKey": return try device.restoreFunctionKey()
        case "previewFunctionKeyRecovery": return try device.previewFunctionKeyRecovery()
        case "confirmFunctionKeyRecovery": return try device.confirmFunctionKeyRecovery(command)
        case "adaptKeys": return try adaptation.apply(command)
        case "keyMappingStatus": return try adaptation.status(command)
        case "restoreKeys": return try adaptation.restore()
        case "systemIdle":
            let seconds = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: UInt32.max)!)
            return ["idleMs": seconds.isFinite && seconds >= 0 ? seconds * 1000 : NSNull(), "recordsKeys": false]
        case "side":
            var expectedProfile: UInt8? = nil
            if let raw = command["expectedProfile"] {
                guard let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
                      value.doubleValue == 0 || value.doubleValue == 1 else { throw failure("INVALID_SIDE", "expectedProfile must be 0 or 1.") }
                expectedProfile = UInt8(value.intValue)
            }
            if command["restore"] as? Bool == true { return try device.restoreSide(expectedProfile: expectedProfile) }
            guard let color = command["color"] as? String else { throw failure("INVALID_SIDE", "side requires a color string.") }
            return try device.setSide(color: parseColor(color), brightness: command["brightness"] as? Int ?? 60, expectedProfile: expectedProfile)
        case "restore":
            var expectedProfile: UInt8? = nil
            if let raw = command["expectedProfile"] {
                guard let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
                      value.doubleValue == 0 || value.doubleValue == 1 else { throw failure("INVALID_RESTORE", "expectedProfile must be 0 or 1.") }
                expectedProfile = UInt8(value.intValue)
            }
            return try device.restore(expectedProfile:expectedProfile)
        case "disconnect":
            var keyErrors = [String]()
            do { _ = try adaptation.restore() } catch { keyErrors.append(String(describing: error)) }
            if device.hasLostFunctionKeyRecovery {keyErrors.append("F4 原恢复记录缺失，无法确认恢复。")}
            else if device.controlReady && device.ownsFunctionKeyChanges {
                do { _ = try device.restoreFunctionKey() } catch { keyErrors.append(String(describing: error)) }
            }
            var result = try device.disconnect()
            if !keyErrors.isEmpty { result["keyRestoreErrors"] = keyErrors }
            return result
        case "keyMonitor": return try keys.configure(command)
        case "triggerMonitor": return try trigger.configure(command, keyMap: { try? device.readKeymap() })
        case "codexProcess":
            // Public process metadata; no AX tree, chat text or private IPC.
            let processes = NSRunningApplication.runningApplications(withBundleIdentifier:"com.openai.codex").filter{!$0.isTerminated}
            let applicationURL = processes.first?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier:"com.openai.codex")
            var result: [String: Any] = ["installed":applicationURL != nil,"running":!processes.isEmpty,"processCount":processes.count]
            if let url=applicationURL, let bundle=Bundle(url:url) {
                result["version"] = bundle.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? ""
            }
            if processes.count == 1, let process=processes.first, let launch=process.launchDate {
                result["pid"] = Int(process.processIdentifier)
                result["launchedAtMs"] = launch.timeIntervalSince1970 * 1000
            }
            return result
        case "codexPrepare": return try CodexControls.prepare()
        case "shortcut": return try keys.shortcut(command)
        case "codexControl":
            var opener: (() throws -> Void)? = nil
            if command["action"] as? String == "toggleFastMode",let shortcut=CodexModelPickerOpener.parse(command["opener"]) {
                opener = { [self] in
                    _ = try keys.shortcut(["keyCode":shortcut.keyCode,"modifiers":shortcut.modifiers,
                        "phase":"tap","target":"com.openai.codex","activateTarget":false])
                }
            }
            return try CodexControls.perform(command,openModelPicker:opener)
        case "quit": stopping = true; return ["quitting": true]
        default: throw failure("UNKNOWN_OPERATION", "Unknown operation: \(op)")
        }
    }
    func shutdown() {
        _ = CodexControls.finishOwnedDictation()
        stopping = true
        if !processing { finishShutdown() }
    }
    func finishInput() {
        inputEnded = true
        if !processing { drain() }
    }
    private func finishShutdown() {
        guard !finishing else { return }
        finishing = true
        keys.releaseShortcut()
        keys.stop()
        trigger.stop()
        var keysRestored = true
        var keysDeferred = false
        do {
            _ = try adaptation.restore()
            guard !device.hasLostFunctionKeyRecovery else {throw failure("KEY_LEASE_BACKUP","F4 原恢复记录缺失，无法确认恢复；已停止后续修改。")}
            if device.controlReady && device.ownsFunctionKeyChanges {keysDeferred = try device.restoreFunctionKey()["deferred"] as? Bool == true}
            else if device.hasFunctionKeyBackup {
                guard !device.ownsFunctionKeyChanges else {
                    throw failure("KEY_RECOVERY_REQUIRED","当前键盘兼容性尚未确认，功能键临时键位尚未恢复，原备份已保留。")
                }
                // Merely identifying an incompatible keyboard never claims an
                // older journal or touches its keymap during a clean exit.
                keysDeferred=true
            }
        } catch {
            keysRestored = false
            diagnostic("Key restore failed: \(error)")
            emit(["event":"keyRestoreFailed", "error":String(describing:error)])
        }
        let lightingRestored = device.shutdown()
        emit(["event":"shutdownComplete", "lightingRestored":lightingRestored && !device.hasPendingBackups,
              "lightingDeferred":lightingRestored && device.hasPendingBackups, "keysRestored":keysRestored && !keysDeferred,"keysDeferred":keysDeferred])
        let restored = lightingRestored && keysRestored
        Darwin.exit(restored ? 0 : 2)
    }
}

func testSharedFunctionInputLifecycle(_ check:@escaping (Bool,String)throws->Void) throws {
    for model in [USBKeyboardModel.node75LP,.node75HP,.node100LP,.node100HP,.air100] {
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent("nuphylab-shared-input-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:directory)}
        let factory=[105,106,32262,32263,32264,32278,172,174,171,168,170,169]
        var original=Array(repeating:0,count:model.keymapKeyCount),win=original
        for i in 0..<12 {original[i+1]=factory[i];win[i+1]=58+i}
        let expectedPositions=model == .air100 ? [4,11,12] : [4,9,10,11,12]
        let gestures=model == .air100 ? [170,169] : [32283,168,171,170,169]
        original.replaceSubrange(model.matrixKeyCount..<model.keymapKeyCount,with:gestures)
        win.replaceSubrange(model.matrixKeyCount..<model.keymapKeyCount,with:gestures)
        var mac=original,writes=0,failAt=0,editAt=0,port=1
        var usbSerial="self-test"
        var clock:TimeInterval=0,slowAfter:Int?=nil,frameCost:TimeInterval=0
        let version=model.qualifiedFirmware.split(separator:".").map{UInt8($0)!}
        let firmware:[UInt8]=[version[2],version[1],version[0],170,version[3],0,0,0]
        let device=Air75Device(backupURL:directory.appendingPathComponent("lighting.json"),testModel:model,testLocation:{port},testSerial:{usbSerial},testUptime:{clock},testExchange:{frame in
            let op=frame[1],n=Int(frame[4]),address=Int(frame[5]) | Int(frame[6])<<8
            if let slowAfter=slowAfter,writes>=slowAfter {clock+=frameCost}
            var payload=[UInt8]()
            switch op {
            case 0xa1:payload=firmware
            case 0xa0:payload=[0,8,4,model.rows,model.columns,0x80 | UInt8(model.extraKeys),0,0]
            case 0xd1:payload=[UInt8(model.totalCount)]
            case 0xd5:payload=[1,50,4,0,1,0,0,5,128,2,20,2,1,0,255,0,0]
            case 0xd2:payload=Array(repeating:0,count:n)
            case 0xb1,0xb2:
                let layerBytes=model.keymapKeyCount*2,layer=address/layerBytes,offset=address%layerBytes
                let keys=layer==4 ? win : op==0xb1 ? original : mac
                let bytes=keys.flatMap{[UInt8($0>>8),UInt8($0&255)]}
                payload=Array(bytes[offset..<offset+n])
            case 0xb3:
                try check(n==2 && frame[7]==0 && expectedPositions.contains(address/2),"shared-input lease never addresses touch/encoder or ordinary typing positions")
                let value=Int(frame[8])<<8 | Int(frame[9])
                try check(value==57+address/2 || value==original[address/2],"only corresponding F usage or original factory value may be written")
                writes+=1;mac[address/2]=value;payload=Array(frame[8..<8+n])
                if writes==editAt {mac[expectedPositions[1]]=4}
                if writes==failAt {throw failure("HID_TIMEOUT","injected lost ACK after partial lease")}
            default:throw failure("SELF_TEST","Unexpected shared lease operation")
            }
            var reply=[UInt8](repeating:0,count:64);reply[0]=0xaa;reply[1]=op
            reply.replaceSubrange(4..<8,with:frame[4..<8]);reply.replaceSubrange(8..<8+n,with:payload);reply[3]=S4.checksum(reply);return reply
        })
        _ = try device.connect()
        let keys=(1...12).map{"F\($0)"}
        let prepared=try device.prepareFunctionKey(keys)
        try check(prepared["keys"] as? [String] == expectedPositions.map{"F\($0)"},"model exposes only F4 and actual shared-media F keys")
        try check(writes==expectedPositions.count && Array(mac.suffix(model.extraKeys))==gestures,"all touch/encoder factory gestures stay byte-identical")
        var expected=original;for position in expectedPositions {expected[position]=57+position}
        try check(mac==expected,"complete map contains only the bounded F-row changes")
        let same=writes;_ = try device.prepareFunctionKey(keys)
        try check(writes==same,"polling verified shared row performs zero repeated writes")
        _ = try device.restoreFunctionKey()
        try check(mac==original && !device.hasFunctionKeyBackup,"normal mode exit restores all matrix and gesture entries")
        // A failed second write must undo the first and the uncertain second.
        failAt=writes+2
        do {_ = try device.prepareFunctionKey(keys);throw failure("SELF_TEST","partial shared lease accepted")}
        catch let error as BridgeError {try check(error.code=="HID_TIMEOUT","partial write failure remains visible")}
        try check(mac==original && !device.hasFunctionKeyBackup,"partial/uncertain shared lease rolls back completely")
        failAt=0
        let beforeSlow=writes,startClock=clock
        slowAfter=writes+1;frameCost=0.51
        do {_ = try device.prepareFunctionKey(keys);throw failure("SELF_TEST","slow multi-key transaction exceeded its budget")}
        catch let error as BridgeError {try check(error.code=="KEY_LEASE_TIMEOUT","one native deadline covers slow frames and nested rollback")}
        try check(clock-startClock<8.52 && writes>beforeSlow && device.hasFunctionKeyBackup,"deadline retains uncertain partial lease before parent twelve-second timeout")
        let afterTimeout=writes
        slowAfter=nil;frameCost=0
        try check(writes==afterTimeout,"expired operation emits no asynchronous follow-on writes")
        _ = try device.restoreFunctionKey()
        try check(mac==original && !device.hasFunctionKeyBackup,"later explicit restore uses a new budget to recover original")
        editAt=writes+1
        do {_ = try device.prepareFunctionKey(keys);throw failure("SELF_TEST","interleaved external acquire edit accepted")}
        catch let error as BridgeError {try check(error.code=="KEY_LEASE_CHANGED","interleaved acquire edit stops remaining writes")}
        var externallyEdited=original;externallyEdited[expectedPositions[1]]=4
        try check(mac==externallyEdited && !device.hasFunctionKeyBackup,"acquire rollback preserves newer external edit and restores earlier writes")
        editAt=0;mac=original
        _ = try device.prepareFunctionKey(keys)
        editAt=writes+1
        let interleavedRestore=try device.restoreFunctionKey()
        try check(mac==externallyEdited && interleavedRestore["externalChangePreserved"] as? Bool == true && !device.hasFunctionKeyBackup,"per-write restore preserves interleaved external edit and archives original")
        editAt=0;mac=original
        _ = try device.prepareFunctionKey(keys)
        _ = try device.prepareFunctionKey(["F11"])
        var onlyVolume=original;onlyVolume[11]=68
        try check(mac==onlyVolume,"changing bindings retires obsolete leases before taking a new one")
        _ = try device.restoreFunctionKey()
        _ = try device.prepareFunctionKey(keys)
        mac[11]=4
        let preserved=try device.restoreFunctionKey()
        var edited=original;edited[11]=4
        try check(mac==edited && preserved["externalChangePreserved"] as? Bool == true && !device.hasFunctionKeyBackup,"external F-row edit is retained while every other leased key is restored")
        mac=original
        _ = try device.prepareFunctionKey(keys);device.didRemove();_ = try device.connect()
        try check(device.keyRecovery["blocking"] as? Bool == true,"replug cannot assume ownership of earlier firmware changes")
        let preview=try device.previewFunctionKeyRecovery()
        try check(preview["canConfirm"] as? Bool == true,"full matrix and gesture readback qualifies same-board recovery")
        _ = try device.confirmFunctionKeyRecovery(["token":preview["token"]!,"sameKeyboard":true])
        try check(mac==original && !device.hasFunctionKeyBackup,"confirmed recovery restores entire shared row and leaves gestures intact")
        _ = try device.prepareFunctionKey(keys);device.didRemove();_ = try device.connect()
        let changedPreview=try device.previewFunctionKeyRecovery()
        editAt=writes+1
        do {_ = try device.confirmFunctionKeyRecovery(["token":changedPreview["token"]!,"sameKeyboard":true]);throw failure("SELF_TEST","confirmed recovery overwrote interleaved edit")}
        catch let error as BridgeError {try check(error.code=="KEY_RECOVERY_STALE","confirmed recovery detects changed whole map before next write")}
        try check(mac[expectedPositions[1]]==4 && device.hasFunctionKeyBackup,"confirmed recovery retains new edit and pending original")
        editAt=0;_ = try device.restoreFunctionKey();mac=original
        // The fake uses the same namespace selection as production, including
        // a device with no serial moving away and back to its original port.
        usbSerial="";device.didRemove();_ = try device.connect()
        _ = try device.prepareFunctionKey(keys)
        let originalURL=device.functionKeyBackupURL,beforePortMove=writes
        port=2;device.didRemove();_ = try device.connect()
        try check(!device.hasLostFunctionKeyRecovery && !device.hasFunctionKeyBackup && FileManager.default.fileExists(atPath:originalURL.path) && writes==beforePortMove,"empty-serial new port never inherits ownership or loses old original")
        port=1;device.didRemove();_ = try device.connect()
        try check(device.hasFunctionKeyBackup && !device.hasLostFunctionKeyRecovery && !device.ownsFunctionKeyChanges && writes==beforePortMove,"return to empty-serial original port remains recoverable without restarting")
        let returnPreview=try device.previewFunctionKeyRecovery()
        _ = try device.confirmFunctionKeyRecovery(["token":returnPreview["token"]!,"sameKeyboard":true])
        try check(mac==original && !device.hasFunctionKeyBackup,"same-board confirmation completes empty-serial return recovery")
        _ = try device.disconnect()
    }
}

func testFunctionKeyLifecycle(_ check:@escaping (Bool,String)throws->Void, model:USBKeyboardModel = .air75) throws {
    let dir=FileManager.default.temporaryDirectory.appendingPathComponent("nuphylab-function-lease-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
    defer {try? FileManager.default.removeItem(at:dir)}
    var journal=dir.appendingPathComponent("function-key-backup.json")
    let layerBytes = model.keymapKeyCount * 2
    var mac=Array(repeating:0,count:model.keymapKeyCount),win=mac
    let factory=[105,106,32262,32263,32264,32278,172,174,171,168,170,169]
    for i in 0..<12 {mac[i+1]=factory[i];win[i+1]=58+i}
    let original=mac
    let version = model.qualifiedFirmware.split(separator:".").map{UInt8($0)!}
    let initialFirmware:[UInt8] = [version[2],version[1],version[0],170,version[3],0,0,0]
    var currentFirmware=initialFirmware,mode:UInt8=0,writes=0,denyWrite=false,failAck=false
    let device=Air75Device(backupURL:dir.appendingPathComponent("lighting.json"),testModel:model,testExchange:{ frame in
        let op=frame[1],n=Int(frame[4]),address=Int(frame[5]) | Int(frame[6]) << 8
        var payload=[UInt8]()
        switch op {
        case 0xa1: payload=currentFirmware
        case 0xa0: payload=[mode,8,4,model.rows,model.columns,0x80 | UInt8(model.extraKeys),0,0]
        case 0xd1: payload=[UInt8(model.totalCount)]
        case 0xd5: payload=model.isAir75Family ? [6,25,4,0,1,0,0,1,64,4,60,0,1,0,255,0,0,0,0,0,0,0] : [6,25,4,0,1,0,0,1,64,2,60,0,1,0,255,0,0]
        case 0xd2: payload=Array(repeating:0,count:n)
        case 0xb1,0xb2:
            let layer=address/layerBytes,offset=address%layerBytes
            let keys=layer==4 ? win : op==0xb1 ? original : mac
            let bytes=keys.flatMap{[UInt8($0 >> 8),UInt8($0 & 255)]}
            payload=Array(bytes[offset..<(offset+n)])
        case 0xb3:
            try check(FileManager.default.fileExists(atPath:journal.path),"F4 journal exists before every mutation")
            writes+=1
            try check(n==2 && address==8 && frame[7]==0,"F4 lease only touches exact Mac base position")
            if !denyWrite {mac[address/2]=Int(frame[8]) << 8 | Int(frame[9])}
            if failAck {failAck=false;throw failure("HID_TIMEOUT","lost mutation ACK")}
            payload=Array(frame[8..<(8+n)])
        default: throw failure("SELF_TEST","Unexpected function lease command")
        }
        var reply=[UInt8](repeating:0,count:64);reply[0]=0xaa;reply[1]=op
        reply.replaceSubrange(4..<8,with:frame[4..<8]);reply.replaceSubrange(8..<(8+n),with:payload)
        reply[3]=S4.checksum(reply);return reply
    })
    _ = try device.connect()
    journal=device.functionKeyBackupURL
    let initialMap=try device.readKeymap()
    try check(initialMap["matrixKeyCount"] as? Int == model.matrixKeyCount && initialMap["keymapKeyCount"] as? Int == model.keymapKeyCount,"model-specific matrix excludes only its encoder entries")
    try check(initialMap["functionKeyLeaseSupported"] as? Bool == true && initialMap["protocol"] as? String == (model.protocolName + "-keymap"),"function-key protocol capability belongs to the identified model")
    try check(try device.prepareFunctionKey()["leased"] as? Bool == true,"factory F4 leased")
    try check(mac[4]==61 && writes==1,"only factory F4 becomes standard F4")
    _ = try device.prepareFunctionKey()
    try check(writes==1,"unchanged F4 lease is never rewritten on polling")
    let data=try Data(contentsOf:journal)
    let durable=try JSONDecoder().decode(FunctionKeyBackup.self,from:data)
    try check(durable.original==original && durable.modelId == model.rawValue && durable.keymapKeyCount == model.keymapKeyCount,"entire original model-specific base map and identity are preserved")
    try FileManager.default.removeItem(at:journal)
    let beforeMissingJournal=writes
    do {_ = try device.restoreFunctionKey();throw failure("SELF_TEST","missing owned F4 journal reported restored")}
    catch let error as BridgeError {
        try check(error.code=="KEY_LEASE_BACKUP" && device.ownsFunctionKeyChanges && writes==beforeMissingJournal,
                  "missing F4 backup cannot clear current mutation ownership or claim restoration")
    }
    try data.write(to:journal,options:.atomic)
    var wrongIdentity=durable
    wrongIdentity.modelId = model == .air75 ? USBKeyboardModel.kick75.rawValue : USBKeyboardModel.air75.rawValue
    try JSONEncoder().encode(wrongIdentity).write(to:journal,options:.atomic)
    let beforeInvalid=writes
    do {_ = try device.restoreFunctionKey();throw failure("SELF_TEST","cross-model function-key record accepted")}
    catch let error as BridgeError {try check(error.code=="KEY_LEASE_BACKUP" && writes==beforeInvalid && device.hasFunctionKeyBackup,"cross-model lease recovery never writes or removes the original")}
    try data.write(to:journal,options:.atomic)
    if model == .air75 {
        var legacy=durable;legacy.modelId=nil;legacy.productID=nil;legacy.keymapKeyCount=nil
        try JSONEncoder().encode(legacy).write(to:journal,options:.atomic)
    }
    mode=1;_ = try device.restoreFunctionKey()
    try check(mac==original && writes==2 && !device.hasFunctionKeyBackup,"switching to Win restores saved Mac F4 without changing Win")
    mode=0;_ = try device.prepareFunctionKey();device.didRemove()
    try check(try device.restoreFunctionKey()["deferred"] as? Bool == true,"unplug retains durable F4 restoration")
    _ = try device.connect()
    try check(mac[4]==61 && device.hasFunctionKeyBackup && device.keyRecovery["blocking"] as? Bool == true,"reopened USB retains a pending lease until same-keyboard confirmation")
    let reconnectPreview=try device.previewFunctionKeyRecovery()
    _ = try device.confirmFunctionKeyRecovery(["token":reconnectPreview["token"]!,"sameKeyboard":true])
    try check(mac==original && !device.hasFunctionKeyBackup,"confirmed reconnect restores a pending lease")
    denyWrite=true
    do {_ = try device.prepareFunctionKey();throw failure("SELF_TEST","ignored F4 write accepted")}
    catch let error as BridgeError {try check(error.code=="KEY_LEASE_VERIFY","write must be read back")}
    try check(mac==original && !device.hasFunctionKeyBackup,"ignored write safely retires unchanged original")
    denyWrite=false;failAck=true
    do {_ = try device.prepareFunctionKey();throw failure("SELF_TEST","lost ACK accepted")}
    catch let error as BridgeError {try check(error.code=="HID_TIMEOUT","uncertain mutation is surfaced")}
    try check(mac==original && !device.hasFunctionKeyBackup,"lost ACK after actual mutation is rolled back")
    _ = try device.prepareFunctionKey();mac[4]=4
    _ = try device.restoreFunctionKey()
    try check(mac[4]==4 && !device.hasFunctionKeyBackup,"new user F4 assignment is preserved")
    try check(try FileManager.default.contentsOfDirectory(atPath:journal.deletingLastPathComponent().appendingPathComponent("key-recovery-history").path).filter{$0.hasPrefix("function-key-") && !$0.hasSuffix("audit.json")}.count==2,"confirmed recovery and external-edit backups are archived")
    mac=original;_ = try device.prepareFunctionKey();currentFirmware[0] += 1
    let before=writes
    do {_ = try device.restoreFunctionKey();throw failure("SELF_TEST","cross-firmware F4 restore accepted")}
    catch let error as BridgeError {try check(error.code=="KEY_LEASE_CHANGED","cross-firmware leased key fails closed")}
    try check(writes==before && device.hasFunctionKeyBackup,"cross-firmware recovery never writes stale key data")
    currentFirmware=initialFirmware;_ = try device.connect()
    if device.hasFunctionKeyBackup {
        let p=try device.previewFunctionKeyRecovery()
        _ = try device.confirmFunctionKeyRecovery(["token":p["token"]!,"sameKeyboard":true])
    }
    mac[4]=62
    try check(try device.prepareFunctionKey()["leased"] as? Bool == false,"custom F4 mapping is never overwritten")
    for (page,usage):(UInt32,UInt32) in [(12,0x29f),(12,0xcf),(1,0x9b)] {
        let src=UInt64(page)<<32|UInt64(usage),row=["HIDKeyboardModifierMappingSrc":src,"HIDKeyboardModifierMappingDst":UInt64(0x70000003c)]
        try check(KeyAdaptation.validMappings([row],bluetooth:false),"verified factory special usage is accepted for USB")
        try check(!KeyAdaptation.validMappings([row],bluetooth:true),"factory special usage is not guessed for Bluetooth")
        try check(KeyAdaptation.serviceAcceptsSource(src,conforms:{p,u in p==page && u==(page==1 ? 0x80 : 1)}),"special usage targets its own HID service collection")
    }
    for (address,payload):(Int,[UInt8]) in [(1,[0,61]),(228,[0,61]),(8,[0,4]),(8,[])] {
        do {_ = try S4.frame(command:0xb3,length:2,address:address,payload:payload,key:0);throw failure("SELF_TEST","arbitrary B3 accepted")}
        catch let error as BridgeError {try check(error.code=="INVALID_FRAME","B3 cannot write arbitrary keys/layers")}
    }
    let released=try device.disconnect()
    try check(released["unsafeWritesNeeded"] as? Bool == false && released["functionKeyRecoveryPending"] as? Bool == false,
              "verified clean disconnect explicitly clears both mutation and F4 recovery flags")
    try check(released["identified"] as? Bool == false && released["firmwareDetectionAvailable"] as? Bool == false,
              "clean disconnect explicitly retires USB firmware identity")
}

func testAirLinkColorGuard(_ check:@escaping (Bool,String)throws->Void) throws {
    let fw:[UInt8]=[0,0,2,170,7,0,0,0]
    for (name,color) in [("unstableArm",[64,0,14]),("unstableWake",[86,15,0]),("retainedWake",[64,0,14]),("retainedRestore",[64,0,14]),("customOriginal",[255,255,255]),("side",[64,0,14]),("stableRed",[64,0,0]),("stableCyan",[0,128,128]),("stableYellow",[255,255,0])] {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent("nuphylab-airlink-color-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:dir)}
        var state:[UInt8]=[6,1,2,0,0,0,0,0,0,4,60,2,1,0,255,0,0,0,255,0,0,2]
        state.replaceSubrange(6..<9,with:color.map(UInt8.init));if name=="customOriginal" {state[0]=21};let original=state
        var palette=[UInt8](repeating:0,count:252),writes=[UInt8]()
        let exchange:([UInt8]) throws -> [UInt8] = {frame in
            let op=frame[1],n=Int(frame[4]),address=Int(frame[5])|Int(frame[6])<<8
            let payload:[UInt8]
            switch op {
            case 0xa1:payload=fw
            case 0xa0:payload=[0,8,4,6,16,130,0,0]
            case 0xd1:payload=[104]
            case 0xd5:payload=state
            case 0xd2:
                let rgb=S4.renderedCustomColors(palette,firmware:fw)+[UInt8](repeating:0,count:60)
                payload=Array(rgb[address..<(address+n)])
            case 0xd6:
                payload=Array(frame[8..<(8+n)]);writes.append(op)
                state.replaceSubrange(address..<(address+n),with:payload)
                // AIRLINK activity can return raw cache, then HSV reconstruction.
                // Accepted main colors must be exact in either representation.
                if address<=6 && address+n>=9 {
                    let raw=Array(state[6..<9])
                    if name != "unstableWake" { state.replaceSubrange(6..<9,with:S4.mainColorReadback(raw)) }
                }
            case 0xd8:
                payload=Array(frame[8..<(8+n)]);writes.append(op)
                for offset in stride(from:0,to:n,by:4) {let i=Int(payload[offset])*3;palette.replaceSubrange(i..<(i+3),with:payload[(offset+1)..<(offset+4)])}
            default:throw failure("SELF_TEST","unexpected color guard request")
            }
            var reply=[UInt8](repeating:0,count:64);reply[0]=0xaa;reply[1]=op;reply.replaceSubrange(4..<8,with:frame[4..<8]);reply.replaceSubrange(8..<(8+n),with:payload);reply[3]=S4.checksum(reply);return reply
        }
        let device=Air75Device(backupURL:dir.appendingPathComponent("lighting.json"),testSerial:{"012345ABCDEF"},testExchange:exchange)
        _ = try device.connect()
        var retained:Data?
        if name.hasPrefix("retained") {
            let record=LightingBackup(createdAt:"test",serial:"012345ABCDEF",firmware:fw,state:original,renderedColors:[UInt8](repeating:0,count:312),lightingProfile:0)
            let data=try JSONEncoder().encode(record);try data.write(to:device.backupURL);retained=data
        }
        if name.hasPrefix("retained") {
            do {
                if name=="retainedRestore" {_ = try device.restore(expectedProfile:0)}
                else {_ = try device.armConnectionWake(expectedProfile:0)}
                throw failure("SELF_TEST","unsupported original color accepted")
            } catch let error as BridgeError {try check(error.code=="AIRLINK_COLOR_RESTORE_UNVERIFIED","uncertain original refuses takeover before mutation")}
            try check(writes.isEmpty && state==original,"uncertain original color causes zero D6/D8")
            if let retained {try check(try Data(contentsOf:device.backupURL)==retained,"nonstable historical original remains byte identical")}
        } else if name=="side" {
            _ = try device.setSide(color:[24,40,56],brightness:15,expectedProfile:0)
            _ = try device.restoreSide(expectedProfile:0)
            try check(state==original && !device.recoveryPending,"side-only path preserves even a nonstable main RGB exactly")
        } else {
            if name == "unstableArm" { _ = try device.arm() } else { _ = try device.armConnectionWake(expectedProfile:0) }
            _ = try device.restore(expectedProfile:0)
            try check(state==original && !device.recoveryPending,"verified AIRLINK original restores in its own raw or HSV readback branch")
        }
    }
}

func testAirLinkLighting(_ check: @escaping (Bool,String) throws -> Void) throws {
    let kick: [UInt8] = [3,0,5,170,8,0,227,227], node: [UInt8] = [3,0,2,170,8,0,227,227]
    for model in [USBKeyboardModel.air75,.air75ISO,.air75JIS] {
        for fw: [UInt8] in [[0,0,2,170,7,0,0,0], [2,0,2,170,8,0,227,227]] {
            try testAirLinkCustomTakeover(check,model:model,fw:fw)
        }
    }
    for (model, fw, legacy) in [(USBKeyboardModel.kick75,kick,[UInt8(18),0,4,170,6,0,0,0]),
                                (.node75LP,node,[UInt8(10),0,1,170,6,0,0,0])] {
        let preset: [UInt8] = [22,65,3,0,1,2,255,255,255,2,50,3,1,0,255,0,0,2,7,8,9,4]
        try check(S4.validState(preset,firmware:fw,model:model) && S4.supportsPerKey(fw,model:model), "\(model) 22-byte presets and D8")
        try check(!S4.readableState(Array(preset.prefix(17)),firmware:fw,model:model), "\(model) truncated preset rejected")
        try check(!model.supportsBoardSleep(fw) && !model.supportsWakeAnimation(fw), "\(model) manual lighting cannot grant automatic or sleep writes")
        try check(S4.stateLength(legacy,model:model) == 17 && S4.supportsPerKey(legacy,model:model), "\(model) legacy D8 retained")
        let white = [UInt8](repeating:255,count:model.keyCount*3)
        try check(S4.renderedCustomColors(white,firmware:legacy,model:model) == white, "\(model) original palette remains unscaled")
        try check(S4.renderedCustomColors(white,firmware:fw,model:model).allSatisfy{$0 == 200}, "\(model) every key uses value 200, without AIR module dimming")
        for i in [0,2,3,4,5] {
            var invalid = fw; invalid[i] &+= 1
            try check(S4.stateLength(invalid,model:model) == nil, "\(model) unreviewed schema rejected")
        }
        try testAirLinkCustomTakeover(check,model:model,fw:fw)
    }
    try check(S4.stateLength(node,model:.node75HP) == nil && S4.stateLength(kick,model:.node75LP) == nil, "no cross-model extension")
}
func testAirLinkCustomTakeover(_ check: @escaping (Bool,String) throws -> Void, model: USBKeyboardModel, fw:[UInt8]) throws {
    let keyBytes = model.keyCount * 3
    for scenario in ["direct", "brightnessLast", "restart", "roundingRecovery", "interruptedCapture", "unstable", "otherProfile", "unrepresentable"] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nuphylab-custom-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("lighting.json")
        let original: [UInt8] = [21,37,2,0,1,3,64,0,14,model.sideModeLimit,60,2,1,0,255,0,0,3,12,34,56,2]
        let originalRaw = (0..<keyBytes).map { UInt8(($0 * 31 + 13) % 256) }
        var state = original, raw = originalRaw, profile: UInt8 = 0
        let dimmed = ["brightnessLast", "restart", "roundingRecovery"].contains(scenario)
        var value = dimmed ? 74 : 50
        var writes = [UInt8](), readsAtZero = 0, disturbed = false
        func pixels() -> [UInt8] {
            raw.enumerated().map { index, byte in
                let scaled = Int(byte) * value / 255
                return UInt8(model.isAir75Family && index >= keyBytes - 2 ? scaled * 150 / 255 : scaled)
            }
        }
        let originalPixels = pixels()
        var recoveringLegacySide = false
        var allowRGB = false
        let exchange: ([UInt8]) throws -> [UInt8] = { frame in
            let op = frame[1], n = Int(frame[4]), address = Int(frame[5]) | Int(frame[6]) << 8
            let payload: [UInt8]
            switch op {
            case 0xa1: payload = fw
            case 0xa0: payload = [profile,8,4,model.rows,model.columns,UInt8(128+model.extraKeys),0,0]
            case 0xd1: payload = [UInt8(model.totalCount)]
            case 0xd5:
                guard n == 22 else { throw failure("SELF_TEST","AIRLINK D5 length") }
                payload = state
            case 0xd2:
                var output = pixels() + [UInt8](repeating:0, count:model.sideCount*3)
                if address == 0 { readsAtZero += 1 }
                if scenario == "unstable" && readsAtZero.isMultiple(of: 2) { output[0] ^= 1 }
                if scenario == "unrepresentable" && value == 200 { output[1] = 211 }
                payload = Array(output[address..<(address+n)])
            case 0xd6:
                payload = Array(frame[8..<(8+n)])
                try check(address+n <= 17 && (address != 0 || n <= 5 || payload[5] == state[5]), "D6 preserves firmware-owned preset and alias")
                if model == .air75ISO {
                    try check(address+n <= 9 || (recoveringLegacySide && address == 9 && n == 8), "ISO side writes restricted to recovery of a legacy lease")
                }
                try check(frame[7] == 0 && profile == 0, "custom capture never writes to the other profile")
                writes.append(op)
                state.replaceSubrange(address..<(address+n), with: payload)
                if address <= 1 && address+n > 1 { value = 2 * Int(state[1]) }
                if address <= 6 && address+n >= 9 { value = 200 * Int(state[6..<9].max()!) / 255 }
                if !disturbed && state[1] == 100 {
                    disturbed = true
                    if scenario == "interruptedCapture" { throw failure("HID_TIMEOUT", "lost setting acknowledgement") }
                    if scenario == "otherProfile" { profile = 1 }
                }
            case 0xd8:
                try check(allowRGB && profile == 0 && frame[7] == 0, "D8 can only follow durable palette capture")
                payload = Array(frame[8..<(8+n)])
                for i in stride(from: 0, to: n, by: 4) {
                    guard let logical = model.rgbWriteIndices.firstIndex(of:Int(payload[i])) else { throw failure("SELF_TEST","D8 outside key matrix") }
                    let offset = logical * 3
                    raw.replaceSubrange(offset..<(offset+3), with: payload[(i+1)..<(i+4)])
                }
                writes.append(op)
            default: throw failure("SELF_TEST", "unexpected custom takeover request")
            }
            var reply = [UInt8](repeating:0,count:64)
            reply[0] = 0xaa; reply[1] = op
            reply.replaceSubrange(4..<8, with: frame[4..<8])
            reply.replaceSubrange(8..<(8+n), with: payload)
            reply[3] = S4.checksum(reply)
            return reply
        }
        func open() throws -> Air75Device {
            let board = Air75Device(backupURL:path,testModel:model,testSerial:{"AIRLINK-TEST"},testExchange:exchange)
            _ = try board.connect()
            return board
        }
        var device = try open()
        if model == .air75ISO {
            let before = writes.count
            do { _ = try device.setSide(color:[255,0,0], brightness:50); throw failure("SELF_TEST", "ISO accepted a side command") }
            catch let error as BridgeError { try check(error.code == "SIDE_LIGHT_UNSUPPORTED" && writes.count == before, "ISO side request fails before any write") }
        }
        if ["unstable","unrepresentable","otherProfile","interruptedCapture"].contains(scenario) {
            do { _ = try device.arm(); throw failure("SELF_TEST","invalid capture granted a lease") }
            catch let e as BridgeError { try check(["ORIGINAL_LIGHTING_CHANGED","CUSTOM_BACKUP_LOSSY","LIGHTING_PROFILE_CHANGED","HID_TIMEOUT"].contains(e.code),"\(scenario) reports the cause") }
            try check(!writes.contains(0xd8) && raw == originalRaw, "failed preflight preserves every raw palette byte")
            if scenario == "otherProfile" {
                profile = 0; device = try open()
                _ = try device.restore(expectedProfile:0)
            }
            try check(!device.recoveryPending && state == original && pixels() == originalPixels, "failed preflight restores original or defers to correct profile")
            continue
        }
        _ = try device.arm()
        let data = try Data(contentsOf:device.backupURL)
        let journal = try JSONDecoder().decode(LightingBackup.self, from:data)
        try check(journal.schema == 3 && journal.customColors?.count == keyBytes && journal.brightnessLast == dimmed, "original palette and verified brightness path saved before first paint")
        allowRGB = true
        let frame = (0..<keyBytes).map { UInt8(($0 * 17 + 101) % 256) }
        _ = try device.paint(frame, verify:true)
        try check(raw == frame, "\(model) all logical keyboard pixels accounted for")
        if scenario == "roundingRecovery" {
            // Model a durably captured table whose full readback is exact but
            // whose ambiguous raw entries differ at the original brightness.
            var retained = journal
            let full = S4.renderedCustomColors(originalRaw, firmware:fw, model:model)
            let otherEnd = try S4.paletteFromRendered(full, firmware:fw, high:true, model:model)
            try check(otherEnd != journal.customColors, "alternate full-bright inverse exists")
            retained.customColors = otherEnd
            try JSONEncoder().encode(retained).write(to:device.backupURL,options:.atomic)
        }
        var expected = original
        if model == .air75ISO {
            try check(journal.mainOnly == true, "ISO main lease owns only the key lights")
            if scenario == "direct" {
                state[10] = 44
                expected[10] = 44
                let writeCount = writes.count
                let sideRestore = try device.restoreSide(expectedProfile:0)
                try check(sideRestore["changed"] as? Bool == false && writes.count == writeCount && state[10] == 44, "a main-only ISO lease cannot restore an external side setting")
            } else if scenario == "restart" {
                var legacy = journal
                legacy.mainOnly = nil
                try JSONEncoder().encode(legacy).write(to:device.backupURL,options:.atomic)
                state[10] = 0
                recoveringLegacySide = true
            }
        }
        if ["restart", "roundingRecovery"].contains(scenario) { device = try open() }
        _ = try device.restore(expectedProfile:0)
        try check(state == expected && pixels() == originalPixels && !device.recoveryPending, "all original custom LEDs and brightness verified including after reopening")
    }
}

func testAirLinkKeyRecovery(_ check:@escaping (Bool,String)throws->Void) throws {
    let model=USBKeyboardModel.air75
    for scenario in ["restore","alreadyOriginal","wrongSerial","oldUnqualified","futureFirmware","otherKey","customF4","factoryDrift","staleToken","ignoredWrite","lateExternalEdit","modeChanged","modeBeforePreview","archiveModeChanged","archiveFinalModeChange","mapDriftDuringVerification","mapDriftDuringDefaults","unchangedSerial"] {
    let dir=FileManager.default.temporaryDirectory.appendingPathComponent("nuphylab-confirmed-f4-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
    defer {try? FileManager.default.removeItem(at:dir)}
    var mac=Array(repeating:0,count:model.keymapKeyCount),win=mac
    let factory=[105,106,32262,32263,32264,32278,172,174,171,168,170,169]
    for i in 0..<12 {mac[i+1]=factory[i];win[i+1]=58+i}
    let original=mac
    var factoryMac=original,serial="NuPhy Keybord 0720"
    let initialFirmware:[UInt8]=model == .kick75 ? [18,0,4,170,6,0,0,0] : [23,0,1,170,6,0,0,0]
    var firmware=initialFirmware,port=1,writes=0,denyWrite=false
    var mode:UInt8=0,slotSeen=false,poison=false,finalRace=false,identityReads=0
    if scenario == "oldUnqualified" {firmware[0]=24}
    let layerBytes=model.keymapKeyCount*2
    let exchange:([UInt8]) throws -> [UInt8] = {frame in
        let op=frame[1],n=Int(frame[4]),address=Int(frame[5])|Int(frame[6])<<8
        let payload:[UInt8]
        switch op {
        case 0xa1:
            if finalRace {
                identityReads+=1
                if identityReads==2 {
                    if scenario=="archiveFinalModeChange" {mode=1}
                    if scenario=="mapDriftDuringVerification" {mac[20]=77}
                }
            }
            if poison && slotSeen {mac[4]=4;poison=false}
            payload=firmware
        case 0xa0:payload=[mode,8,4,6,model.columns,2,0,0]
        case 0xd1:payload=[UInt8(model.totalCount)]
        case 0xd5:payload=model == .kick75 ? [6,25,4,0,1,0,0,1,64,2,60,0,1,0,255,0,0] : [6,25,4,0,1,0,0,1,64,4,60,0,1,0,255,0,0,0,0,0,0,0]
        case 0xd2:payload=Array(repeating:0,count:n)
        case 0xb1,0xb2:
            if finalRace && scenario=="mapDriftDuringDefaults" && identityReads>=2 && op==0xb1 {mac[20]=77}
            if op == 0xb2 && address == 8 && n == 2 {slotSeen=true}
            let layer=address/layerBytes,offset=address%layerBytes
            let values=layer==4 ? win : op==0xb1 ? factoryMac : mac
            let bytes=values.flatMap{[UInt8($0>>8),UInt8($0&255)]}
            payload=Array(bytes[offset..<(offset+n)])
        case 0xb3:
            try check(address==8 && n==2 && frame[7]==0,"confirmed recovery writes only the physical Mac F4 position")
            writes+=1;payload=Array(frame[8..<(8+n)])
            if !denyWrite {mac[4]=Int(frame[8])<<8|Int(frame[9])}
        default:throw failure("SELF_TEST","Unexpected confirmed recovery command")
        }
        var reply=Array(repeating:UInt8(0),count:64);reply[0]=0xaa;reply[1]=op
        reply.replaceSubrange(4..<8,with:frame[4..<8]);reply.replaceSubrange(8..<(8+n),with:payload);reply[3]=S4.checksum(reply);return reply
    }
    let device=Air75Device(backupURL:dir.appendingPathComponent("lighting.json"),testModel:model,testLocation:{port},testSerial:{serial},testExchange:exchange)
    _ = try device.connect();_ = try device.prepareFunctionKey()
    let journal=device.functionKeyBackupURL,data=try Data(contentsOf:journal),before=writes
    device.didRemove();firmware=[0,0,2,170,7,0,0,0];serial="012345ABCDEF"
    if ["alreadyOriginal","archiveModeChanged","archiveFinalModeChange"].contains(scenario) {mac=original}
    if scenario == "unchangedSerial" {serial="NuPhy Keybord 0720"}
    if scenario == "wrongSerial" {serial="unexpected-new-identifier"}
    if scenario == "futureFirmware" {firmware[0]=1}
    if scenario == "otherKey" {mac[20]=77}
    if scenario == "customF4" {mac[4]=4}
    if scenario == "factoryDrift" {factoryMac[20]=77}
    let connected=try device.connect()
    try check(writes==before,"AIRLINK \(scenario): reconnect never blindly restores an old firmware key")
    if scenario == "wrongSerial" {
        try check(!device.hasFunctionKeyBackup && (try Data(contentsOf:journal)) == data, "an unrelated serial cannot claim the unlabelled original F4 record")
        continue
    }
    if scenario == "futureFirmware" {
        let preview = try device.previewFunctionKeyRecovery()
        try check(connected["protocolReady"] as? Bool == true &&
                  (connected["capabilities"] as? [String:Any])?["perKey"] as? Bool == true &&
                  preview["canConfirm"] as? Bool == false && writes == before &&
                  (try Data(contentsOf:journal)) == data,"compatible lighting must not widen legacy F4 recovery eligibility")
        continue
    }
    try check(connected["protocolReady"] as? Bool == true && (connected["capabilities"] as? [String:Any])?["perKey"] as? Bool == true,"AIRLINK \(scenario): exact reviewed firmware passes read-only probes")
    try check(device.hasFunctionKeyBackup && (try Data(contentsOf:journal))==data,"cross-firmware original-looking keymap still requires explicit same-board confirmation")
    if scenario == "modeBeforePreview" {mode=1}
    let preview=try device.previewFunctionKeyRecovery()
    let eligible=["restore","alreadyOriginal","staleToken","ignoredWrite","lateExternalEdit","modeChanged","archiveModeChanged","archiveFinalModeChange","mapDriftDuringVerification","mapDriftDuringDefaults"].contains(scenario)
    try check(preview["canConfirm"] as? Bool == eligible,"AIRLINK \(scenario): exact firmware/serial scheme/full default and current keymaps gate explicit recovery")
    if !eligible {
        try check((try Data(contentsOf:journal))==data && writes==before,"AIRLINK \(scenario): mismatch never changes the journal or keys")
        continue
    }
    do {_ = try device.confirmFunctionKeyRecovery(["token":preview["token"]!,"sameKeyboard":false]);throw failure("SELF_TEST","upgrade inferred same board")}
    catch let error as BridgeError {try check(error.code=="KEY_RECOVERY_CONFIRMATION" && writes==before,"AIRLINK recovery requires explicit same-board confirmation")}
    if scenario == "staleToken" {
        device.didRemove();port+=1;_ = try device.connect()
        do {_ = try device.confirmFunctionKeyRecovery(["token":preview["token"]!,"sameKeyboard":true]);throw failure("SELF_TEST","stale upgrade confirmation accepted")}
        catch let error as BridgeError {try check(error.code != "SELF_TEST" && writes==before && (try Data(contentsOf:journal))==data,"USB change invalidates upgrade confirmation before any write")}
        continue
    }
    if scenario == "ignoredWrite" {
        denyWrite=true
        do {_ = try device.confirmFunctionKeyRecovery(["token":preview["token"]!,"sameKeyboard":true]);throw failure("SELF_TEST","ignored upgraded restore accepted")}
        catch let error as BridgeError {try check(error.code=="KEY_LEASE_VERIFY" && (try Data(contentsOf:journal))==data,"ignored AIRLINK B3 retains the full old journal for recovery")}
        denyWrite=false
    }
    let fresh=try device.previewFunctionKeyRecovery()
    if ["lateExternalEdit","modeChanged","archiveModeChanged","archiveFinalModeChange","mapDriftDuringVerification","mapDriftDuringDefaults"].contains(scenario) {
        if scenario == "lateExternalEdit" {slotSeen=false;poison=true}
        else if ["archiveFinalModeChange","mapDriftDuringVerification","mapDriftDuringDefaults"].contains(scenario) {finalRace=true;identityReads=0}
        else {mode=1}
        let beforeAttempt=writes
        do {_ = try device.confirmFunctionKeyRecovery(["token":fresh["token"]!,"sameKeyboard":true]);throw failure("SELF_TEST","racing upgrade edit accepted")}
        catch let error as BridgeError {
            try check(error.code != "SELF_TEST" && (try Data(contentsOf:journal))==data,"upgrade race retains original journal and never reports success")
            if scenario == "lateExternalEdit" {try check(mac[4]==4,"late independent F4 edit is never overwritten by delayed metadata probes")}
            else {try check(writes==beforeAttempt,"profile or full-map change invalidates upgraded restore/archive before B3")}
        }
        continue
    }
    let result=try device.confirmFunctionKeyRecovery(["token":fresh["token"]!,"sameKeyboard":true])
    if scenario == "alreadyOriginal" {try check(writes==before && result["writesPerformed"] as? Bool == false,"confirmed already-original upgrade archives without B3")}
    try check(result["verified"] as? Bool == true && mac==original && !device.hasFunctionKeyBackup,"AIRLINK \(scenario): only F4 restored, all 98 entries read back")
    let history=journal.deletingLastPathComponent().appendingPathComponent("key-recovery-history")
    let archives=try FileManager.default.contentsOfDirectory(at:history,includingPropertiesForKeys:nil).filter{!$0.lastPathComponent.hasSuffix("audit.json")}
    try check(archives.count==1 && (try Data(contentsOf:archives[0]))==data,"confirmed upgrade archives original bytes, never rewrites the old serial or firmware")
    _ = try device.prepareFunctionKey();_ = try device.restoreFunctionKey()
    try check(mac==original && !device.hasFunctionKeyBackup,"fresh AIRLINK F4 lease and automatic same-firmware restoration work normally")
    _ = try device.disconnect()
    }
    let fw:[UInt8]=[0,0,2,170,7,0,0,0]
    try check(S4.stateLength(fw)==22 && S4.supportsPerKey(fw) && USBKeyboardModel.air75.supportsBoardSleep(fw),"reviewed AIRLINK state/colour/sleep capabilities")
    try check(USBKeyboardModel.air75.supportsWakeAnimation([2,0,2,170,8,0,227,227]) &&
              !USBKeyboardModel.air75.supportsWakeAnimation([3,0,2,170,8,0,227,227]),"automatic wake is independent of manual lighting")
    for next:[UInt8] in [[1,0,2,170,7,0,0,0],[0,1,2,170,7,0,0,0],[2,0,2,170,8,0,227,227],[1,1,2,170,9,0,0,0]] {
        for model in [USBKeyboardModel.air75, .air75ISO, .air75JIS] {
            try check(S4.stateLength(next,model:model)==22 && S4.supportsPerKey(next,model:model) &&
                      !model.supportsBoardSleep(next),"AIRLINK lighting revisions do not grant sleep writes")
        }
    }
    for unknown:[UInt8] in [[2,0,3,170,8,0,0,0],[0,1,2,170,6,0,0,0],[0,0,2,0,8,0,0,0],[0,0,2,170,7,1,0,0]] {
        try check(S4.stateLength(unknown)==nil && !S4.supportsPerKey(unknown) && !USBKeyboardModel.air75.hasQualifiedFirmware(unknown),"future AIRLINK variants are not implicitly qualified")
    }
    var a:[UInt8]=[6,25,2,0,0,2,0,0,0,4,60,2,1,17,255,0,0,2,255,0,0,94],b=a
    b[5]=3;b[13]=99;b[17]=3;b[21]=93
    let plan=try S4.stateWritePlan(a,current:b,firmware:fw)
    try check(plan.count==1 && plan[0].payload.count==17 && plan[0].payload[5]==3,"AIRLINK prefix writes preserve live preset aliases and never send unowned extension bytes")
    try check(S4.ownedStateMatches(a,b,firmware:fw),"AIRLINK owned comparison ignores only documented keyboard-owned fields")
    a[10]=61;try check(!S4.ownedStateMatches(a,b,firmware:fw),"AIRLINK verification still detects an incorrect side brightness")
}

func testFunctionKeyRecoveryLifecycle(_ check:@escaping (Bool,String)throws->Void,model:USBKeyboardModel) throws {
    let dir=FileManager.default.temporaryDirectory.appendingPathComponent("nuphylab-confirmed-f4-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
    defer {try? FileManager.default.removeItem(at:dir)}
    var mac=Array(repeating:0,count:model.keymapKeyCount),win=mac
    let factory=[105,106,32262,32263,32264,32278,172,174,171,168,170,169]
    for i in 0..<12 {mac[i+1]=factory[i];win[i+1]=58+i}
    let original=mac
    let initialFirmware:[UInt8]=model == .kick75 ? [18,0,4,170,6,0,0,0] : [23,0,1,170,6,0,0,0]
    var firmware=initialFirmware,port=1,writes=0,denyWrite=false
    let layerBytes=model.keymapKeyCount*2
    let exchange:([UInt8]) throws -> [UInt8] = {frame in
        let op=frame[1],n=Int(frame[4]),address=Int(frame[5])|Int(frame[6])<<8
        let payload:[UInt8]
        switch op {
        case 0xa1:payload=firmware
        case 0xa0:payload=[0,8,4,6,model.columns,2,0,0]
        case 0xd1:payload=[UInt8(model.totalCount)]
        case 0xd5:payload=model == .kick75 ? [6,25,4,0,1,0,0,1,64,2,60,0,1,0,255,0,0] : [6,25,4,0,1,0,0,1,64,4,60,0,1,0,255,0,0,0,0,0,0,0]
        case 0xd2:payload=Array(repeating:0,count:n)
        case 0xb1,0xb2:
            let layer=address/layerBytes,offset=address%layerBytes
            let values=layer==4 ? win : op==0xb1 ? original : mac
            let bytes=values.flatMap{[UInt8($0>>8),UInt8($0&255)]}
            payload=Array(bytes[offset..<(offset+n)])
        case 0xb3:
            try check(address==8 && n==2 && frame[7]==0,"confirmed recovery writes only the physical Mac F4 position")
            writes+=1;payload=Array(frame[8..<(8+n)])
            if !denyWrite {mac[4]=Int(frame[8])<<8|Int(frame[9])}
        default:throw failure("SELF_TEST","Unexpected confirmed recovery command")
        }
        var reply=Array(repeating:UInt8(0),count:64);reply[0]=0xaa;reply[1]=op
        reply.replaceSubrange(4..<8,with:frame[4..<8]);reply.replaceSubrange(8..<(8+n),with:payload);reply[3]=S4.checksum(reply);return reply
    }
    let device=Air75Device(backupURL:dir.appendingPathComponent("lighting.json"),testModel:model,testLocation:{port},testExchange:exchange)
    _ = try device.connect()
    try check(JSONSerialization.isValidJSONObject(device.keyRecovery),"empty recovery state is valid JSON")
    _ = try device.prepareFunctionKey()
    try check(JSONSerialization.isValidJSONObject(device.keyRecovery) && device.keyRecovery["status"] as? String == "active" && device.keyRecovery["ownsCurrentHandle"] as? Bool == true,"active lease is valid JSON and explicitly owns its current handle")
    let journal=device.functionKeyBackupURL,data=try Data(contentsOf:journal),oldWrites=writes
    port=2;device.didRemove();let connected=try device.connect()
    try check(connected["protocolReady"] as? Bool == true && connected["readOnly"] as? Bool == false,"an old F4 record does not disable validated RGB")
    try check((connected["capabilities"] as? [String:Any])?["functionKeyAdaptation"] as? Bool == true,"F4 recovery does not remove the protocol's other function keys")
    try check(device.keyRecovery["blocking"] as? Bool == true && device.keyRecovery["ownsCurrentHandle"] as? Bool == false && writes==oldWrites && (try Data(contentsOf:journal))==data,"changed port explicitly has no current-handle ownership, preserves journal and performs no automatic B3")
    let map=try device.readKeymap()
    try check(map["functionKeyLeaseSupported"] as? Bool == false && map["functionKeyLease"] as? Bool == false,"unconfirmed lease is not advertised as an active owned lease")
    let preview=try device.previewFunctionKeyRecovery()
    try check(JSONSerialization.isValidJSONObject(preview),"recovery preview is valid JSON including null fields")
    try check(preview["canConfirm"] as? Bool == true && preview["action"] as? String == "restore","matching full keymap permits explicit same-board confirmation after moving ports")
    do {_ = try device.confirmFunctionKeyRecovery(["token":preview["token"]!,"sameKeyboard":false]);throw failure("SELF_TEST","missing same-board confirmation accepted")}
    catch let error as BridgeError {try check(error.code=="KEY_RECOVERY_CONFIRMATION" && writes==oldWrites,"confirmation is never inferred from matching generic identity")}
    let confirmed=try device.confirmFunctionKeyRecovery(["token":preview["token"]!,"sameKeyboard":true])
    try check(confirmed["verified"] as? Bool == true && mac==original && !device.hasFunctionKeyBackup,"confirmed restoration verifies the complete original map")
    let history=journal.deletingLastPathComponent().appendingPathComponent("key-recovery-history")
    let archives=try FileManager.default.contentsOfDirectory(at:history,includingPropertiesForKeys:nil).filter{$0.pathExtension=="json" && !$0.lastPathComponent.hasSuffix("audit.json")}
    try check(archives.count==1 && (try Data(contentsOf:archives[0]))==data,"original port metadata and every original journal byte are preserved in history")
    do {_ = try device.confirmFunctionKeyRecovery(["token":preview["token"]!,"sameKeyboard":true]);throw failure("SELF_TEST","confirmation token was reused")}
    catch let error as BridgeError {try check(error.code=="KEY_RECOVERY_CONFIRMATION","successful recovery consumes its token")}
    _ = try device.prepareFunctionKey();port=3;device.didRemove();_ = try device.connect()
    let data2=try Data(contentsOf:journal),stale=try device.previewFunctionKeyRecovery(),beforeStale=writes
    mac[20]=77
    do {_ = try device.confirmFunctionKeyRecovery(["token":stale["token"]!,"sameKeyboard":true]);throw failure("SELF_TEST","changed keymap accepted")}
    catch let error as BridgeError {try check(error.code=="KEY_RECOVERY_STALE" && writes==beforeStale && (try Data(contentsOf:journal))==data2,"stale preview cannot overwrite new typing keys or remove the journal")}
    try check(try device.previewFunctionKeyRecovery()["canConfirm"] as? Bool == false,"a different non-F4 map cannot be confirmed")
    mac=original;mac[4]=61
    let changedRecordPreview=try device.previewFunctionKeyRecovery()
    let altered=try JSONDecoder().decode(FunctionKeyBackup.self,from:data2)
    let replacement=FunctionKeyBackup(firmware:altered.firmware,serial:altered.serial,locationId:99,position:altered.position,original:altered.original,modelId:altered.modelId,productID:altered.productID,keymapKeyCount:altered.keymapKeyCount)
    try JSONEncoder().encode(replacement).write(to:journal)
    do {_ = try device.confirmFunctionKeyRecovery(["token":changedRecordPreview["token"]!,"sameKeyboard":true]);throw failure("SELF_TEST","changed record accepted")}
    catch let error as BridgeError {try check(error.code=="KEY_RECOVERY_STALE" && writes==beforeStale,"preview is bound to the exact old record bytes")}
    try data2.write(to:journal)
    firmware[0]=model == .kick75 ? 15 : 24;_ = try device.connect()
    try check(try device.previewFunctionKeyRecovery()["canConfirm"] as? Bool == false && writes==beforeStale,"firmware mismatch cannot be overridden by same-board confirmation")
    firmware=initialFirmware;_ = try device.connect();mac=original
    let already=try device.previewFunctionKeyRecovery(),beforeArchive=writes
    try check(already["alreadyRestored"] as? Bool == true && already["action"] as? String == "archiveVerifiedOriginal","already-original F4 offers archive-only recovery")
    let archived=try device.confirmFunctionKeyRecovery(["token":already["token"]!,"sameKeyboard":true])
    try check(archived["writesPerformed"] as? Bool == false && writes==beforeArchive && !device.hasFunctionKeyBackup,"archive-only confirmation never writes USB")
    _ = try device.prepareFunctionKey();port=4;device.didRemove();_ = try device.connect()
    let denied=try device.previewFunctionKeyRecovery(),deniedData=try Data(contentsOf:journal);denyWrite=true
    do {_ = try device.confirmFunctionKeyRecovery(["token":denied["token"]!,"sameKeyboard":true]);throw failure("SELF_TEST","unverified restore accepted")}
    catch let error as BridgeError {try check(error.code=="KEY_LEASE_VERIFY" && device.ownsFunctionKeyChanges && device.keyRecovery["ownsCurrentHandle"] as? Bool == true && (try Data(contentsOf:journal))==deniedData,"failed owned recovery retains its exact journal and explicit current-handle ownership")}
    denyWrite=false;let retry=try device.previewFunctionKeyRecovery();_ = try device.confirmFunctionKeyRecovery(["token":retry["token"]!,"sameKeyboard":true])
    try check(mac==original && device.keyRecovery["status"] as? String == "none","verified retry clears the recovery state only after restoring and archiving")
    _ = try device.prepareFunctionKey()
    let samePortData=try Data(contentsOf:journal),beforeFresh=writes
    let fresh=Air75Device(backupURL:dir.appendingPathComponent("lighting.json"),testModel:model,testLocation:{port},testExchange:exchange)
    let freshStatus=try fresh.connect()
    try check(freshStatus["protocolReady"] as? Bool == true && !fresh.ownsFunctionKeyChanges && fresh.keyRecovery["ownsCurrentHandle"] as? Bool == false && fresh.keyRecovery["blocking"] as? Bool == true,
              "a new process never treats a generic serial and matching port as unique physical identity")
    let deferred=try fresh.disconnect()
    try check(deferred["unsafeWritesNeeded"] as? Bool == false && deferred["functionKeyRecoveryPending"] as? Bool == true && writes==beforeFresh && (try Data(contentsOf:journal))==samePortData,
              "unowned recovery disconnect is explicitly deferred with unchanged original bytes and zero writes")
    _ = try fresh.connect();let freshPreview=try fresh.previewFunctionKeyRecovery()
    _ = try fresh.confirmFunctionKeyRecovery(["token":freshPreview["token"]!,"sameKeyboard":true])
    try check(mac==original && !fresh.hasFunctionKeyBackup,"a confirmed fresh-process recovery restores and preserves the original record")
    _ = try fresh.disconnect()

    // An unchanged, already-original layer can retire old bookkeeping without
    // making any claim about which physical keyboard is connected.
    _ = try fresh.connect();_ = try fresh.prepareFunctionKey()
    let observedData=try Data(contentsOf:journal),beforeObserved=writes
    fresh.didRemove();port+=1;mac=original
    let observed=try fresh.connect()
    try check(writes==beforeObserved && !fresh.hasFunctionKeyBackup && mac==original,
              "an already-original unowned map is archived automatically without any USB writes")
    try check((observed["keyRecovery"] as? [String:Any])?["pending"] as? Bool == false && observed["unownedFunctionKeyHistory"] as? Bool == false,
              "read-only archival clears only the matching active bookkeeping")
    let observedArchives=try FileManager.default.contentsOfDirectory(at:history,includingPropertiesForKeys:nil).filter{$0.lastPathComponent.hasPrefix("function-key-observed-original-") && !$0.lastPathComponent.hasSuffix("audit.json")}
    try check(observedArchives.count==1 && (try Data(contentsOf:observedArchives[0]))==observedData,
              "automatic archival preserves every original byte including the former USB port")
    let audit=try JSONSerialization.jsonObject(with:Data(contentsOf:observedArchives[0].appendingPathExtension("audit.json"))) as? [String:Any]
    try check(audit?["action"] as? String == "archiveObservedOriginal" && audit?["automaticReadOnlyVerification"] as? Bool == true &&
              audit?["sameKeyboardConfirmed"] as? Bool == false && audit?["physicalIdentityConfirmed"] as? Bool == false &&
              (audit?["writtenPositions"] as? [Int])?.isEmpty == true && audit?["verifiedKeymapEntries"] as? Int == model.keymapKeyCount,
              "automatic audit states read-only observation and never impersonates physical or human confirmation")
    _ = try fresh.prepareFunctionKey()
    let retainedData=try Data(contentsOf:journal),beforeUnowned=writes
    fresh.didRemove();mac=original;firmware[0]+=1
    _ = try fresh.connect()
    try check(fresh.hasFunctionKeyBackup && (try Data(contentsOf:journal))==retainedData && writes==beforeUnowned,
              "an already-original F4 does not archive a mismatched firmware record")
    firmware=initialFirmware;mac[20]=77;_ = try fresh.connect()
    try check(fresh.hasFunctionKeyBackup && (try Data(contentsOf:journal))==retainedData && writes==beforeUnowned,
              "another changed base-layer key prevents automatic archival without overwriting it")
    mac=original;mac[4]=4;_ = try fresh.connect()
    try check(fresh.hasFunctionKeyBackup && (try Data(contentsOf:journal))==retainedData && writes==beforeUnowned,
              "a custom current F4 is never reinterpreted as an already-original map")
    mac=original;mac[4]=61;let unowned=try fresh.connect(),unownedMap=try fresh.readKeymap()
    try check((unowned["capabilities"] as? [String:Any])?["functionKeyAdaptation"] as? Bool == true &&
              unownedMap["unownedFunctionKeyHistory"] as? Bool == true && unownedMap["functionKeyLease"] as? Bool == false &&
              (unownedMap["active"] as? [Int])?[4]==61 && writes==beforeUnowned && (try Data(contentsOf:journal))==retainedData,
              "an unowned standard F4 remains usable with protocol capabilities intact and no borrowed mutation ownership")
    let historyDisconnect=try fresh.disconnect()
    try check(historyDisconnect["unownedFunctionKeyHistory"] as? Bool == true && historyDisconnect["functionKeyRecoveryPending"] as? Bool == true &&
              historyDisconnect["unsafeWritesNeeded"] as? Bool == false && historyDisconnect["historicalRecoveryLost"] as? Bool == false,
              "safe USB release distinguishes retained unowned history from current-handle restoration failures")
}

func testConnectionRecoveryProbes(_ check: (Bool, String) throws -> Void) throws {
    let directory=FileManager.default.temporaryDirectory.appendingPathComponent("nuphylab-reconnect-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
    defer {try? FileManager.default.removeItem(at:directory)}
    for model in [USBKeyboardModel.air75,.kick75] {
        for fault in ["geometry","state","rgb","session","persistent","firmware","updated","updatedReady"] {
            var commands=[UInt8](), injected=false, identityReads=0
            var sessionKey:UInt8=0
            var clock:TimeInterval = 0
            var firmware:[UInt8]=fault == "firmware" ? [99,9,9,170,6,0,0,0] : model == .kick75 ? [18,0,4,170,6,0,0,0] : [16,0,1,170,6,0,0,0]
            if fault == "updated" || (fault == "updatedReady" && model == .kick75) { firmware[0] = model == .air75 ? 14 : 15 }
            let device=Air75Device(backupURL:directory.appendingPathComponent("\(model.rawValue)-\(fault).json"),testModel:model,testUptime:{clock},testExchange:{frame in
                commands.append(frame[1]);var payload=[UInt8]()
                switch frame[1] {
                case 0xa1:
                    identityReads += 1
                    if fault == "session" && identityReads == 2 {sessionKey=0x37;injected=true}
                    payload=firmware
                case 0xd1:payload=[fault == "persistent" ? 218 : UInt8(model.totalCount)]
                case 0xa0:
                    payload=[0,8,4,6,model.columns,0x82,0,0]
                    if fault == "geometry" && !injected {payload[4]=99;injected=true}
                case 0xd5:
                    payload=[1,100,0,0,0,0,0,0,0,2,65,0,0,0,19,51,68]
                    if S4.isAirLinkLighting(firmware) { payload += [0,0,0,0,0] }
                    if fault == "state" && !injected {payload[1]=255;injected=true}
                case 0xd2:
                    if fault == "rgb" && !injected {injected=true;throw failure("HID_TIMEOUT","simulated transient RGB read timeout")}
                    payload=Array(repeating:0,count:Int(frame[4]^sessionKey))
                default:throw failure("SELF_TEST","Read-only reconnect attempted mutation")
                }
                var reply=[UInt8](repeating:0,count:64);reply[0]=0xaa;reply[1]=frame[1]
                reply.replaceSubrange(4..<8,with:frame[4..<8]);reply.replaceSubrange(8..<(8+payload.count),with:payload.map{$0^sessionKey});reply[3]=S4.checksum(reply)
                return reply
            })
            let state=try device.connect()
            let blocked=fault == "persistent" || fault == "firmware"
            try check(state["protocolReady"] as? Bool == !blocked,"\(model.rawValue) \(fault) bounded read-only probe result")
            try check(!commands.contains{[UInt8(0xb3),0xd6,0xd8].contains($0)},"reconnect probes never write lighting or keys")
            if blocked {
                try check(state["readOnly"] as? Bool == true && identityReads == (fault == "persistent" ? 3 : 1),"permanent failure remains guarded with bounded retries")
            } else if fault == "updated" || fault == "updatedReady" {
                if fault == "updatedReady" { clock += 5 }
                firmware = model == .kick75 ? [19,0,4,170,6,0,0,0] : [2,0,2,170,8,0,227,227]
                commands.removeAll()
                let pending = try device.status()
                try check(pending["protocolReady"] as? Bool == false && commands == [0xa1], "same-handle firmware change retires old capabilities before D5")
                let ready = try device.connect()
                try check(ready["protocolReady"] as? Bool == true && commands.contains(0xd2) && !commands.contains(0xd6) && !commands.contains(0xd8), "updated firmware passes complete read-only geometry, state and RGB probes")
            } else {
                try check(injected && identityReads >= 3,"one transient failure is recovered with a fresh session identity")
                device.didRemove();_ = try device.connect()
                try check(device.controlReady,"same keyboard reconnects after a physical removal event")
            }
        }
    }
}

func testIdentifiedReadOnlyLifecycle(_ check: (Bool, String) throws -> Void) throws {
    let directory=FileManager.default.temporaryDirectory.appendingPathComponent("nuphylab-identified-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
    defer {try? FileManager.default.removeItem(at:directory)}
    for model in [USBKeyboardModel.air75,.kick75] {
        var commands=[UInt8]()
        let firmware:[UInt8]=model == .kick75 ? [15,0,4,170,6,0,0,0] : [14,0,1,170,6,0,0,0]
        let device=Air75Device(backupURL:directory.appendingPathComponent("\(model.rawValue).json"),testModel:model,testExchange:{frame in
            commands.append(frame[1])
            let payload:[UInt8]
            switch frame[1] {
            case 0xa1:payload=firmware
            case 0xd1:payload=[218]
            default:throw failure("SELF_TEST","An incompatible keyboard received a non-identity request.")
            }
            var reply=[UInt8](repeating:0,count:64)
            reply[0]=0xaa;reply[1]=frame[1]
            reply.replaceSubrange(4..<8,with:frame[4..<8])
            reply.replaceSubrange(8..<(8+payload.count),with:payload)
            reply[3]=S4.checksum(reply)
            return reply
        })
        let result=try device.connect()
        try check(result["connected"] as? Bool == true && result["identified"] as? Bool == true && result["firmwareDetectionAvailable"] as? Bool == true,"invalid LED count retains USB identity for firmware guidance")
        try check(result["firmwareVersion"] as? String == S4.firmwareVersion(firmware) && result["modelId"] as? String == model.rawValue,"invalid LED count retains the actual model and firmware")
        try check(result["readOnly"] as? Bool == true && result["protocolReady"] as? Bool == false && result["errorCode"] as? String == "WRONG_LED_COUNT","invalid LED count is explicitly read-only and reports its cause")
        try check(result["ledCount"] as? Int == 218 && result["expectedLedCount"] as? Int == model.totalCount,"observed count never replaces the expected model geometry")
        let capabilities=result["capabilities"] as? [String:Any] ?? [:]
        try check(["perKey","mainWholeZone","sideWholeZone","stockEffects","functionKeyAdaptation","readProbeVerified","connectionWake","boardSleepLease"].allSatisfy{capabilities[$0] as? Bool == false},"all write capabilities stay disabled after a failed probe")
        try check(commands == [0xa1,0xd1,0xa1,0xd1,0xa1,0xd1],"failed D1 only retries identity and count, never lighting or keymap writes")
        _ = try device.status()
        try check(commands == [0xa1,0xd1,0xa1,0xd1,0xa1,0xd1],"status on an identified keyboard is read-only and does not probe unknown state")
        for operation in [ { _ = try device.arm() }, { _ = try device.armConnectionWake() }, { _ = try device.nativeLighting(["brightness":50]) }, { _ = try device.restore() },
                           { _ = try device.readState() }, { _ = try device.readRGB() }, { _ = try device.readKeymap() } ] {
            do {try operation();throw failure("SELF_TEST","incompatible keyboard accepted a write operation")}
            catch let error as BridgeError {try check(error.code != "SELF_TEST","incompatible keyboard rejects writes before USB mutation")}
        }
        // Existing records belong to their original session and must not be
        // loaded, migrated, restored, deleted or rewritten by this read-only path.
        let lighting=Data("preserved lighting journal".utf8),keys=Data("preserved F4 journal".utf8)
        try FileManager.default.createDirectory(at:device.backupURL.deletingLastPathComponent(),withIntermediateDirectories:true)
        try lighting.write(to:device.backupURL);try keys.write(to:device.functionKeyBackupURL)
        do {_ = try device.restoreFunctionKey();throw failure("SELF_TEST","read-only F4 restoration accepted")}
        catch let error as BridgeError {try check(error.code != "SELF_TEST","read-only session retains a previous F4 record")}
        let disconnected=try device.disconnect()
        try check(disconnected["connected"] as? Bool == false && disconnected["unsafeWritesNeeded"] as? Bool == false,"identified read-only device releases cleanly without claiming mutations")
        try check(disconnected["identified"] as? Bool == false && disconnected["firmwareDetectionAvailable"] as? Bool == false && disconnected["functionKeyRecoveryPending"] as? Bool == (model != .air75),
                  "read-only disconnect never attributes an unresolved Air75 F4 record to the current board")
        try check((try Data(contentsOf:device.backupURL)) == lighting && (try Data(contentsOf:device.functionKeyBackupURL)) == keys,"read-only disconnect leaves every original recovery byte untouched")
        try check(commands == [0xa1,0xd1,0xa1,0xd1,0xa1,0xd1],"read-only operation and disconnect never send D6, D8 or B3")
    }
}

func testBoardSleepLifecycle(_ check: (Bool, String) throws -> Void) throws {
    // Transaction doubles only. F3/F5 field ownership is independently proved
    // by the official binary offsets recorded in firmware-analysis.md.
    final class Board {
        var firmware: [UInt8] = [23,0,1,170,6,0,0,0]
        var serial = "self-test"
        var profile: UInt8 = 0
        var sleep: [UInt8] = [1,6,30,97]
        var state: [UInt8] = [6,60,2,0,1,0,255,255,255,2,0,0,0,0,0,0,0,0,0,0,0,0]
        var frames = [[UInt8]]()
        var writes = [UInt8]()
        var reads = 0
        var onWrite: ((UInt8) throws -> Void)?
        var beforeRead: ((Int) -> Void)?
        var failBeforeWrite = false
        var failAfterWrite = false
        var failRestore = false
        var wrongAck = false
        var ignoreSleepWrite = false
        var changeTimeAfterWrite = false
        var failNextD6 = false
        func exchange(_ frame: [UInt8]) throws -> [UInt8] {
            frames.append(frame)
            let command = frame[1], length = Int(frame[4]), address = Int(frame[5]) | Int(frame[6]) << 8
            var payload: [UInt8]
            switch command {
            case 0xa1: payload = firmware
            case 0xa0: payload = [profile,8,4,6,firmware[2] == 4 ? 15 : 16,2,0,0]
            case 0xd1: payload = [firmware[2] == 4 ? 85 : 104]
            case 0xd5: payload = Array(state.prefix(length))
            case 0xd2: payload = Array(repeating:0,count:length)
            case 0xf3:
                reads += 1;beforeRead?(reads);payload = sleep
            case 0xf5:
                let enabled = frame[8]
                try onWrite?(enabled)
                if failBeforeWrite { failBeforeWrite = false;throw failure("SLEEP_TEST_WRITE","simulated rejected sleep write") }
                if enabled == 1 && failRestore { throw failure("SLEEP_TEST_RESTORE","simulated rejected sleep restoration") }
                if !ignoreSleepWrite { sleep[0] = enabled }
                writes.append(enabled)
                if changeTimeAfterWrite { sleep[1] &+= 1;changeTimeAfterWrite = false }
                if failAfterWrite { failAfterWrite = false;throw failure("SLEEP_TEST_ACK","simulated lost sleep ACK") }
                payload = [enabled]
                if wrongAck { payload = [enabled == 0 ? 1 : 0];wrongAck = false }
            case 0xd6:
                if failNextD6 { failNextD6 = false;throw failure("SLEEP_TEST_ARM","simulated failed RGB arm") }
                payload = Array(frame[8..<(8+length)])
                state.replaceSubrange(address..<(address+length),with:payload)
            case 0xd8: payload = Array(frame[8..<(8+length)])
            default: throw failure("SELF_TEST","unexpected board sleep fixture command")
            }
            var reply = [UInt8](repeating:0,count:64)
            reply[0] = 0xaa;reply[1] = command
            reply.replaceSubrange(4..<8,with:frame[4..<8])
            reply.replaceSubrange(8..<(8+payload.count),with:payload)
            reply[3] = S4.checksum(reply);return reply
        }
    }
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("nuphylab-sleep-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
    defer { try? FileManager.default.removeItem(at:directory) }
    var sequence = 0
    func make(_ board: Board, model: USBKeyboardModel = .air75) throws -> Air75Device {
        sequence += 1
        let device = Air75Device(backupURL:directory.appendingPathComponent("case-\(sequence)/lighting-backup.json"),testModel:model,testSerial:{board.serial},testExchange:{try board.exchange($0)})
        _ = try device.connect();return device
    }
    func rejected(_ name: String, _ action: () throws -> Void) throws {
        do {try action();throw failure("SELF_TEST",name)}
        catch let error as BridgeError {try check(error.code != "SELF_TEST",name)}
    }
    let board = Board(), device = try make(board)
    try check(((try device.status())["capabilities"] as? [String:Any])?["boardSleepLease"] as? Bool == true,"qualified AIR advertises the exact inspected sleep lease")
    let original = board.sleep
    var durableBeforeMutation = false
    board.onWrite = { enabled in
        if enabled == 0 {
            let saved = try device.boardSleepJournal.read(serial:board.serial,firmware:board.firmware)
            durableBeforeMutation = saved.original == original
        }
    }
    let acquired = try device.acquireBoardSleepLease(expectedProfile:0)
    try check(durableBeforeMutation && acquired["verified"] as? Bool == true && board.sleep == [0,6,30,97],"complete original sleep info is durable before the enable-only write")
    try check((acquired["boardSleepLease"] as? [String:Any])?["ownsChanges"] as? Bool == true && !device.recoveryPending,"sleep ownership is independent of an RGB journal")
    let savedBytes = try Data(contentsOf:device.boardSleepJournal.url), writes = board.writes.count
    let reads = board.reads
    _ = try device.acquireBoardSleepLease()
    try check(board.writes.count == writes && board.reads == reads + 1,"same-session acquisition is one lightweight read with no repeated F5")
    board.profile = 1;_ = try device.status();_ = try device.acquireBoardSleepLease()
    try check(try Data(contentsOf:device.boardSleepJournal.url) == savedBytes,"Mac/Win switch never replaces the board-global baseline")
    _ = try device.restore()
    try check(board.sleep == original && !device.boardSleepLeasePending && !device.recoveryPending,"ordinary restore releases a sleep-only lease without an RGB backup")
    try check(board.frames.filter{$0[1] == 0xf5}.allSatisfy{$0[4] == 1 && $0[5] == 0 && $0[6] == 0 && $0[7] == 0},"all F5 routes are global address-zero one-byte writes")

    for changedIdentity in [false,true] {
        let splitBoard=Board(),split=try make(splitBoard),originalSleep=splitBoard.sleep
        _ = try split.acquireBoardSleepLease(expectedProfile:0)
        let recordURL=split.boardSleepJournal.url,record=try Data(contentsOf:split.boardSleepJournal.url)
        splitBoard.profile=1
        if changedIdentity {
            // A physical USB replacement creates a new transport/identity;
            // changing only the fixture callback cannot mutate a live handle.
            split.didRemove();splitBoard.serial="different-physical-keyboard"
            splitBoard.sleep=originalSleep;_ = try split.connect()
        }
        do {_ = try split.armConnectionWake(expectedProfile:0);throw failure("SELF_TEST","stale wake profile accepted")}
        catch let error as BridgeError {try check(error.code == "LIGHTING_PROFILE_CHANGED","wake preflight error (changedIdentity=\(changedIdentity)): \(error)")}
        try check(!splitBoard.frames.contains{$0[1]==0xd6 || $0[1]==0xd8},"failed wake preflight never writes either lighting profile")
        if changedIdentity {
            try check(splitBoard.writes==[0] && splitBoard.sleep==originalSleep && (try Data(contentsOf:recordURL))==record,"sleep recovery refuses a replacement identity and retains the original")
        } else {
            try check(splitBoard.sleep==originalSleep && splitBoard.writes==[0,1] && !split.boardSleepLeasePending,"wake preflight returns the board-global sleep lease after a profile switch")
        }
    }

    let disabled = Board();disabled.sleep[0] = 0
    let off = try make(disabled), offResult = try off.acquireBoardSleepLease()
    try check(disabled.writes.isEmpty && !off.boardSleepLeasePending && (offResult["boardSleepLease"] as? [String:Any])?["ownsChanges"] as? Bool == false,"already-disabled board sleep needs no mutation or artificial pending original")

    let pendingBoard = Board(), pendingDevice = try make(pendingBoard)
    _ = try pendingDevice.acquireBoardSleepLease()
    let pendingOriginal = try Data(contentsOf:pendingDevice.boardSleepJournal.url)
    pendingDevice.didRemove()
    try check(pendingDevice.shutdown() && pendingBoard.writes == [0] && pendingDevice.boardSleepJournal.exists,"unplugged shutdown retains the original without reopening or sending F5")
    let offlineBase=pendingDevice.boardSleepJournal.url.deletingLastPathComponent().appendingPathComponent("lighting-backup.json")
    for attempt in 1...2 {
        var offlineExchangeCount=0
        let offline=Air75Device(backupURL:offlineBase,testSerial:{pendingBoard.serial},testExchange:{frame in
            offlineExchangeCount+=1;return try pendingBoard.exchange(frame)
        })
        try check(offline.shutdown(),"fresh offline launch \(attempt) defers a valid prior sleep original without a false quit error")
        try check(offlineExchangeCount==0 && (try Data(contentsOf:offline.boardSleepJournal.url))==pendingOriginal,
            "fresh offline quit \(attempt) neither opens a keyboard nor alters its original")
    }
    _ = try pendingDevice.connect();_ = try pendingDevice.acquireBoardSleepLease()
    try check(pendingBoard.writes == [0] && (try Data(contentsOf:pendingDevice.boardSleepJournal.url)) == pendingOriginal,"same-board reconnect resumes the original instead of capturing disabled zero")
    _ = try pendingDevice.releaseBoardSleepLease()
    try check(pendingBoard.sleep[0] == 1,"resumed sleep lease restores the actual original enable")

    let external = Board(), externalDevice = try make(external)
    _ = try externalDevice.acquireBoardSleepLease()
    let externalBytes = try Data(contentsOf:externalDevice.boardSleepJournal.url)
    external.sleep.replaceSubrange(1..<4,with:[9,44,173])
    let released = try externalDevice.releaseBoardSleepLease()
    let history = released["historyPath"] as? String ?? ""
    try check(external.sleep == [1,9,44,173] && released["preservedExternalChange"] as? Bool == true,"release restores only enable and retains all externally changed timing/reserved bytes")
    try check(!history.isEmpty && (try Data(contentsOf:URL(fileURLWithPath:history))) == externalBytes,"the exact old four-byte record is archived before externally changed times are retained")

    let otherFlag = Board(), otherFlagDevice = try make(otherFlag)
    _ = try otherFlagDevice.acquireBoardSleepLease();otherFlag.sleep[0] = 1
    try rejected("active external enable is never repeatedly disabled") {_ = try otherFlagDevice.acquireBoardSleepLease()}
    try check(otherFlag.writes == [0] && otherFlag.sleep[0] == 1 && !otherFlagDevice.boardSleepLeasePending,"external restoration of the original enable is accepted without another F5")
    let formerlyOff = Board(), formerlyOffDevice = try make(formerlyOff)
    try formerlyOffDevice.boardSleepJournal.save(BoardSleepBackup(createdAt:"prior",serial:formerlyOff.serial,firmware:formerlyOff.firmware,original:[0,6,30,97]))
    let preservedFlag = try formerlyOffDevice.releaseBoardSleepLease()
    try check(formerlyOff.writes.isEmpty && formerlyOff.sleep[0] == 1 && preservedFlag["preservedExternalChange"] as? Bool == true && preservedFlag["restored"] as? Bool == false,"external enable is never disabled when retiring a prior disabled baseline")
    let ignored = Board(), ignoredDevice = try make(ignored)
    ignored.ignoreSleepWrite = true
    try rejected("an echoed F5 without an applied setter cannot be accepted") {_ = try ignoredDevice.acquireBoardSleepLease()}
    try check(ignored.sleep[0] == 1 && ignored.writes == [0] && !ignoredDevice.boardSleepLeasePending,"F3 proves the setter instead of treating an ACK echo as success")
    let beforeRace = Board(), beforeRaceDevice = try make(beforeRace)
    beforeRace.beforeRead = { count in if count == 2 { beforeRace.sleep[1] = 8 } }
    try rejected("a timing change immediately before F5 aborts acquisition") {_ = try beforeRaceDevice.acquireBoardSleepLease()}
    try check(beforeRace.writes.isEmpty && beforeRace.sleep == [1,8,30,97],"prewrite timing races cannot cause even an enable write")

    for mode in ["before","after","ack","time"] {
        let failed = Board(), failedDevice = try make(failed)
        if mode == "before" {failed.failBeforeWrite = true}
        if mode == "after" {failed.failAfterWrite = true}
        if mode == "ack" {failed.wrongAck = true}
        if mode == "time" {failed.changeTimeAfterWrite = true}
        try rejected("\(mode) sleep failure is reported after scoped rollback") {_ = try failedDevice.acquireBoardSleepLease()}
        try check(failed.sleep[0] == 1 && !failedDevice.boardSleepLeasePending,"\(mode) failure restores enable before retiring its original")
        try check(Array(failed.sleep.dropFirst()) == (mode == "time" ? [7,30,97] : [6,30,97]),"\(mode) rollback never replays or changes unowned times")
    }
    let rollback = Board(), rollbackDevice = try make(rollback)
    rollback.failAfterWrite = true;rollback.failRestore = true
    try rejected("failed sleep rollback surfaces retained recovery") {_ = try rollbackDevice.acquireBoardSleepLease()}
    try check(rollbackDevice.boardSleepLeasePending && rollback.sleep[0] == 0,"failed sleep rollback keeps the sole durable original")
    rollback.failRestore = false;_ = try rollbackDevice.releaseBoardSleepLease()
    try check(rollback.sleep[0] == 1 && !rollbackDevice.boardSleepLeasePending,"failed sleep restoration can be retried from the unchanged original")

    for mismatch in ["serial","firmware","flag","short","json"] {
        let mismatched = Board(), mismatchedDevice = try make(mismatched)
        var saved = BoardSleepBackup(createdAt:"fixture",serial:mismatched.serial,firmware:mismatched.firmware,original:mismatched.sleep)
        if mismatch == "serial" {saved.serial = "different-board"}
        if mismatch == "firmware" {saved.firmware[0] = 22}
        if mismatch == "flag" {saved.original[0] = 2}
        if mismatch == "short" {saved.original = [1,6,30]}
        try mismatchedDevice.boardSleepJournal.save(saved)
        if mismatch == "json" {try Data("invalid original".utf8).write(to:mismatchedDevice.boardSleepJournal.url)}
        let exact = try Data(contentsOf:mismatchedDevice.boardSleepJournal.url)
        try rejected("\(mismatch) sleep original fails closed before F5") {_ = try mismatchedDevice.acquireBoardSleepLease()}
        try check(mismatched.writes.isEmpty && (try Data(contentsOf:mismatchedDevice.boardSleepJournal.url)) == exact,"\(mismatch) rejection preserves the exact original bytes")
    }
    for invalid in ["schema","emptySerial","firmware","flag","short","json"] {
        sequence+=1
        var exchanges=0
        let offline=Air75Device(backupURL:directory.appendingPathComponent("case-\(sequence)/lighting-backup.json"),testExchange:{_ in
            exchanges+=1;throw failure("SELF_TEST","offline validation must not open a device")
        })
        var saved=BoardSleepBackup(createdAt:"fixture",serial:"prior-board",firmware:[23,0,1,170,6,0,0,0],original:[1,6,24,4])
        if invalid=="schema" {saved.schema=2}
        if invalid=="emptySerial" {saved.serial=""}
        if invalid=="firmware" {saved.firmware[0]=22}
        if invalid=="flag" {saved.original[0]=2}
        if invalid=="short" {saved.original=[1]}
        try offline.boardSleepJournal.save(saved)
        if invalid=="json" {try Data("invalid original".utf8).write(to:offline.boardSleepJournal.url)}
        let bytes=try Data(contentsOf:offline.boardSleepJournal.url)
        try check(!offline.shutdown(),"offline \(invalid) original remains an actual recovery error")
        try check(exchanges==0 && (try Data(contentsOf:offline.boardSleepJournal.url))==bytes,
            "offline \(invalid) validation preserves exact bytes without hardware IO")
    }
    let changedBoard=Board(),changedDevice=try make(changedBoard)
    _ = try changedDevice.acquireBoardSleepLease();changedDevice.didRemove()
    var changedOriginal=try changedDevice.boardSleepJournal.readRetained();changedOriginal.original[1] &+= 1
    try JSONEncoder().encode(changedOriginal).write(to:changedDevice.boardSleepJournal.url)
    let changedBytes=try Data(contentsOf:changedDevice.boardSleepJournal.url)
    try check(!changedDevice.shutdown(),"owned offline original replacement remains a recovery error")
    try check(changedBoard.writes==[0] && (try Data(contentsOf:changedDevice.boardSleepJournal.url))==changedBytes,
        "owned offline mismatch neither writes nor deletes the replacement")
    let replacement = Board(), replacementDevice = try make(replacement)
    _ = try replacementDevice.acquireBoardSleepLease()
    let firstSleepURL = replacementDevice.boardSleepJournal.url, firstSleep = try Data(contentsOf: firstSleepURL)
    replacementDevice.didRemove();replacement.serial = "replacement-board"
    _ = try replacementDevice.connect()
    let noLease = try replacementDevice.releaseBoardSleepLease()
    try check(noLease["reason"] as? String == "noBoardSleepLease" && !replacementDevice.boardSleepJournal.exists,
              "replacement serial has no inherited sleep lease")
    try check(replacement.writes == [0] && (try Data(contentsOf: firstSleepURL)) == firstSleep,
              "replacement connection sends no sleep restoration and leaves the original record intact")

    for variant in ["unknown","oldKick","emptySerial"] {
        let unsupported = Board()
        if variant == "unknown" {unsupported.firmware[0] = 24}
        if variant == "oldKick" {unsupported.firmware = [15,0,4,170,6,0,0,0]}
        if variant == "emptySerial" {unsupported.serial = ""}
        let unsupportedDevice = try make(unsupported,model:variant == "oldKick" ? .kick75 : .air75)
        try rejected("\(variant) cannot acquire board sleep control") {_ = try unsupportedDevice.acquireBoardSleepLease()}
        try check(!unsupported.frames.contains{$0[1] == 0xf3 || $0[1] == 0xf5},"\(variant) sends neither new sleep read nor write")
    }
    let kickBoard = Board();kickBoard.firmware = [18,0,4,170,6,0,0,0]
    let kickDevice = try make(kickBoard,model:.kick75)
    let kickOriginal = kickBoard.sleep
    _ = try kickDevice.acquireBoardSleepLease()
    let kickPath = kickDevice.boardSleepJournal.url
    let kickBytes = try Data(contentsOf:kickPath)
    let kickSaved = try kickDevice.boardSleepJournal.read(serial:kickBoard.serial,firmware:kickBoard.firmware,productID:0x1026)
    try check(kickSaved.productID == 0x1026 && kickSaved.original == kickOriginal,"Kick records its own exact original before disabling firmware sleep")
    try check(kickPath.path.contains("devices/kick75-1026-") && kickBoard.sleep == [0,6,30,97],"Kick sleep uses its product/serial namespace and changes only the enable flag")
    try rejected("a sleep original cannot cross Kick USB product IDs") {_ = try kickDevice.boardSleepJournal.read(serial:kickBoard.serial,firmware:kickBoard.firmware,productID:0x1027)}
    let legacyAirPath = directory.appendingPathComponent("legacy-air/board-sleep-backup.json")
    try FileManager.default.createDirectory(at:legacyAirPath.deletingLastPathComponent(),withIntermediateDirectories:true)
    let airSaved = BoardSleepBackup(createdAt:"fixture",serial:kickBoard.serial,firmware:[23,0,1,170,6,0,0,0],original:[1,6,30,97])
    try BoardSleepJournal(url:legacyAirPath).save(airSaved)
    try rejected("same serial does not permit cross-model sleep restoration") {_ = try BoardSleepJournal(url:legacyAirPath).read(serial:kickBoard.serial,firmware:kickBoard.firmware,productID:0x1026)}
    kickBoard.profile = 1;_ = try kickDevice.status();_ = try kickDevice.acquireBoardSleepLease()
    try check(kickBoard.writes == [0] && (try Data(contentsOf:kickPath)) == kickBytes,"Kick profile changes do not reset its original or repeat sleep writes")
    kickDevice.didRemove();kickBoard.serial = "replacement-kick";_ = try kickDevice.connect()
    _ = try kickDevice.releaseBoardSleepLease()
    try check(kickBoard.writes == [0] && (try Data(contentsOf:kickPath)) == kickBytes,"replacement Kick neither restores another serial nor deletes its original")
    kickDevice.didRemove();kickBoard.serial = "self-test";_ = try kickDevice.connect()
    _ = try kickDevice.acquireBoardSleepLease()
    try check((try Data(contentsOf:kickPath)) == kickBytes,"reconnecting the original Kick retains the enabled baseline rather than recapturing zero")
    try check(kickDevice.shutdown() && kickBoard.sleep == kickOriginal && !FileManager.default.fileExists(atPath:kickPath.path),"Kick exit restores its original flag and preserves both times and reserved byte")
    try check(kickBoard.writes == [0,1],"one Kick session performs only one disable and one restore")
    try check(kickBoard.frames.filter{$0[1] == 0xf5}.allSatisfy{ $0[4] == 1 && $0[5] == 0 && $0[6] == 0 && $0[7] == 0 },"Kick sleep writes never touch times or profile handles")
    let lost = Board(), lostDevice = try make(lost)
    _ = try lostDevice.acquireBoardSleepLease();try FileManager.default.removeItem(at:lostDevice.boardSleepJournal.url)
    try rejected("missing in-process original never captures disabled zero") {_ = try lostDevice.acquireBoardSleepLease()}
    try check(lost.writes == [0] && lostDevice.boardSleepLeasePending,"lost original remains an explicit unresolved ownership")

    let exitBoard = Board(), exitDevice = try make(exitBoard)
    _ = try exitDevice.acquireBoardSleepLease()
    try check(exitDevice.shutdown() && exitBoard.sleep[0] == 1 && !exitDevice.boardSleepLeasePending,"sleep-only native shutdown releases without requiring lighting mutation")
    let disconnectBoard = Board(), disconnectDevice = try make(disconnectBoard)
    _ = try disconnectDevice.acquireBoardSleepLease();_ = try disconnectDevice.disconnect()
    try check(disconnectBoard.sleep[0] == 1 && !disconnectDevice.boardSleepLeasePending,"disconnect releases board sleep before closing its USB handle")
    let armBoard = Board(), armDevice = try make(armBoard)
    _ = try armDevice.acquireBoardSleepLease();armBoard.failNextD6 = true
    try rejected("RGB arm failure still reports failure") {_ = try armDevice.arm()}
    try check(armBoard.sleep[0] == 1 && !armDevice.boardSleepLeasePending,"native RGB rollback also releases its independent sleep lease")
    for wake in [false,true] {
        let preflight = Board(), preflightDevice = try make(preflight)
        _ = try preflightDevice.acquireBoardSleepLease()
        let invalid = Data("preserved invalid RGB original".utf8)
        try invalid.write(to:preflightDevice.backupURL)
        try rejected("\(wake) RGB preflight failure is reported") {
            if wake {_ = try preflightDevice.armConnectionWake()} else {_ = try preflightDevice.arm()}
        }
        try check(preflight.sleep[0] == 1 && !preflightDevice.boardSleepLeasePending && (try Data(contentsOf:preflightDevice.backupURL)) == invalid,"\(wake) RGB preflight failure releases sleep and retains the unrelated RGB original")
        try check(!preflight.frames.contains{$0[1] == 0xd6 || $0[1] == 0xd8},"\(wake) rejected RGB preflight never adds a lighting write")
    }

    for (command,length,address,payload,handle) in [(UInt8(0xf3),1,0,[UInt8](),UInt8(0)),(0xf3,4,0,[],1),(0xf5,4,0,[0,6,30,0],0),(0xf5,1,1,[0],0),(0xf5,1,0,[2],0),(0xf5,1,0,[0],1)] {
        try rejected("sleep envelope rejects unowned fields and profile routes") {_ = try S4.frame(command:command,length:length,address:address,payload:payload,handle:handle,key:0)}
    }
}

func testConnectionWakeLifecycle(_ check: (Bool, String) throws -> Void) throws {
    // This fixture checks transaction ordering and recovery. The independent
    // official-binary analysis, not this simulated renderer, establishes that
    // brightness and RGB white share HSV V and that same-profile mode 21 keeps
    // the live D8 palette. See release/.../qa/firmware-analysis.md.
    final class Board {
        var firmware: [UInt8] = [23,0,1,170,6,0,0,0]
        var profile: UInt8 = 0
        var state: [UInt8] = [6,70,2,0,1,3,64,128,192,4,60,2,1,0,255,0,0,3,24,48,96,2]
        var palette = (0..<252).map { UInt8(($0 * 73 + 17) % 256) }
        var mutations = [UInt8]()
        var visibleAfterMutation = [[UInt8]]()
        var stateAfterMutation = [[UInt8]]()
        var rgbReads = 0
        var beforeFirstRGB: (() throws -> Void)?
        var failNextRGB = false
        var failRollback = false
        var rollbackBlocked = false
        var profileProbes = 0
        var flipProfileOnProbe: Int?
        var sideIndicatorActive = false
        var ignoreSideMute = false
        var dirtyBlackReadsRemaining = 0
        var dirtyMainIndex = 0
        var dirtyMainForCurrentRead = false
        var blackReadFrames = 0
        init() {
            state.replaceSubrange(6..<9,with:S4.mainColorReadback(Array(state[6..<9])))
        }
        func rendered() -> [UInt8] {
            var result = (0..<252).map { UInt8(($0 * 11) % 128) }
            if state[0] == 21 {
                let value = Int(state[6..<9].max()!) * 200 / 255
                result = palette.enumerated().map { index, color in
                    let scaled = Int(color) * value / 255
                    return UInt8(index >= 250 ? scaled * 150 / 255 : scaled)
                }
            }
            let side = Array(state[14..<17]).map { UInt8(Int($0) * Int(state[10]) / 100) }
            result += (0..<20).flatMap { _ in side }
            if sideIndicatorActive && state[10] == 0 {
                result.replaceSubrange(252..<255, with: [17,34,51])
            }
            return result
        }
        func exchange(_ frame: [UInt8]) throws -> [UInt8] {
            let command = frame[1], length = Int(frame[4])
            let address = Int(frame[5]) | Int(frame[6]) << 8
            var payload: [UInt8]
            switch command {
            case 0xa1: payload = firmware
            case 0xa0:
                profileProbes += 1
                if profileProbes == flipProfileOnProbe { profile = 1 }
                payload = [profile,8,4,6,16,2,0,0]
            case 0xd1: payload = [104]
            case 0xd5: payload = Array(state.prefix(length))
            case 0xd2:
                rgbReads += 1
                if address == 0 {
                    let black = state[0] == 21 && palette.allSatisfy { $0 == 0 }
                    if black { blackReadFrames += 1 }
                    dirtyMainForCurrentRead = black && dirtyBlackReadsRemaining != 0
                    if dirtyMainForCurrentRead && dirtyBlackReadsRemaining > 0 { dirtyBlackReadsRemaining -= 1 }
                }
                var pixels = rendered()
                if dirtyMainForCurrentRead { pixels[dirtyMainIndex * 3] = 1 }
                payload = Array(pixels[address..<(address+length)])
            case 0xd6:
                if rollbackBlocked { throw failure("HID_TIMEOUT", "simulated rollback unavailable") }
                payload = Array(frame[8..<(8+length)])
                state.replaceSubrange(address..<(address+length), with: payload)
                if ignoreSideMute && address <= 10 && address + length > 10 { state[10] = 60 }
                if address <= 6 && address + length >= 9 {
                    state.replaceSubrange(6..<9, with: S4.mainColorReadback(Array(state[6..<9])))
                }
                // Model the inspected setter's final V after the complete D6.
                // A same-profile mode-21 selection does not reload this table.
                mutations.append(command)
                visibleAfterMutation.append(rendered()); stateAfterMutation.append(state)
            case 0xd8:
                if let before = beforeFirstRGB { beforeFirstRGB = nil; try before() }
                if failNextRGB {
                    failNextRGB = false; rollbackBlocked = failRollback
                    throw failure("COLOR_ACK_MISMATCH", "simulated first black packet failure")
                }
                payload = Array(frame[8..<(8+length)])
                for offset in stride(from: 0, to: length, by: 4) {
                    let index = Int(payload[offset]) * 3
                    palette.replaceSubrange(index..<(index+3), with: payload[(offset+1)..<(offset+4)])
                }
                mutations.append(command)
                visibleAfterMutation.append(rendered()); stateAfterMutation.append(state)
            default: throw failure("SELF_TEST", "unexpected connection-wake request")
            }
            guard payload.count == length else { throw failure("SELF_TEST", "incorrect connection-wake reply size") }
            var reply = [UInt8](repeating:0,count:64)
            reply[0] = 0xaa; reply[1] = command
            reply.replaceSubrange(4..<8, with:frame[4..<8])
            reply.replaceSubrange(8..<(8+length), with:payload)
            reply[3] = S4.checksum(reply)
            return reply
        }
        func clearEvidence() {
            mutations.removeAll(); visibleAfterMutation.removeAll(); stateAfterMutation.removeAll(); rgbReads = 0; profileProbes = 0
        }
    }
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("nuphylab-connection-wake-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
    defer {try? FileManager.default.removeItem(at:directory)}
    // Whole cleanup uses the same caller-profile boundary as side cleanup.
    // Switch before entry and at every geometry probe of an actual restore.
    var restoreProbeCount = 0
    for switchProbe in 0...64 {
        if switchProbe>0 && switchProbe>restoreProbeCount {break}
        let mac=Board(),win=Board();win.profile=1
        var selected:UInt8=0,probes=0,injecting=false
        var writes=[UInt8]()
        let scoped=Air75Device(backupURL:directory.appendingPathComponent("scoped-whole-\(switchProbe).json"),testExchange:{frame in
            if injecting && frame[1]==0xa0 {probes+=1;if probes==switchProbe {selected=1}}
            if injecting && [UInt8(0xd6),0xd8,0xf5].contains(frame[1]) {writes.append(frame[7])}
            return try (selected==0 ? mac:win).exchange(frame)
        })
        _ = try scoped.connect();_ = try scoped.arm();selected=1;_ = try scoped.status();_ = try scoped.arm()
        let winState=win.state,winPalette=win.palette
        selected=0;_ = try scoped.status()
        let macJournal=try Data(contentsOf:scoped.journals.url(0)),winJournal=try Data(contentsOf:scoped.journals.url(1))
        injecting=true
        if switchProbe==0 { // Establish the full success-path probe count.
            _ = try scoped.restore(expectedProfile:0);restoreProbeCount=probes
            try check(probes<=64,"all whole-restore geometry probes are covered")
            try check(writes.allSatisfy{$0==0},"scoped whole restore only writes expected profile")
        } else if switchProbe<=restoreProbeCount {
            do {_ = try scoped.restore(expectedProfile:0);throw failure("SELF_TEST","stale whole cleanup accepted")}
            catch let error as BridgeError {try check(error.code=="LIGHTING_PROFILE_CHANGED","whole cleanup rejects a profile change at probe \(switchProbe)")}
            try check(writes.allSatisfy{$0==0} && win.state==winState && win.palette==winPalette,"whole cleanup cannot write the newly selected profile")
            try check((try Data(contentsOf:scoped.journals.url(0)))==macJournal && (try Data(contentsOf:scoped.journals.url(1)))==winJournal,"both profile originals survive interrupted cleanup")
        }
        injecting=false;selected=0;_ = try scoped.status();_ = try scoped.restore(expectedProfile:0)
        selected=1;_ = try scoped.status()
        // A stale observed profile must reject before selecting the Win record.
        let before=win.state,record=try Data(contentsOf:scoped.journals.url(1))
        do {_ = try scoped.restore(expectedProfile:0);throw failure("SELF_TEST","stale whole restore accepted Win")}
        catch let error as BridgeError {try check(error.code=="LIGHTING_PROFILE_CHANGED","cached old profile is rejected before cleanup")}
        try check(win.state==before && (try Data(contentsOf:scoped.journals.url(1)))==record,"stale whole restore preserves the other active journal")
        _ = try scoped.restore() // Explicit unscoped recovery keeps its semantics.
        try check(!scoped.recoveryPending && scoped.deferredProfiles.isEmpty,"both scoped and explicit cleanup finish their own records")
    }
    do {
        let mac=Board(),win=Board();win.profile=1;var selected:UInt8=0,failNextPaint=false
        var unexpectedWrites=[UInt8]()
        let rollback=Air75Device(backupURL:directory.appendingPathComponent("scoped-rollback.json"),testExchange:{frame in
            if failNextPaint && frame[1]==0xd8 {failNextPaint=false;selected=1;throw failure("HID_TIMEOUT","isolated switch after failed paint")}
            if selected==1 && [UInt8(0xd6),0xd8,0xf5].contains(frame[1]) {unexpectedWrites.append(frame[7])}
            return try (selected==0 ? mac:win).exchange(frame)
        })
        _ = try rollback.connect();_ = try rollback.arm();selected=1;_ = try rollback.status();_ = try rollback.arm()
        let winState=win.state,winPalette=win.palette,winJournal=try Data(contentsOf:rollback.journals.url(1))
        selected=0;_ = try rollback.status();_ = try rollback.restore(expectedProfile:0);_ = try rollback.arm();unexpectedWrites.removeAll();failNextPaint=true
        do {_ = try rollback.paint([UInt8](repeating:93,count:252),verify:true);throw failure("SELF_TEST","failed paint accepted")}
        catch let error as BridgeError {try check(error.code=="RESTORE_REQUIRED","rollback retains its failure when the observed profile changed")}
        try check(unexpectedWrites.isEmpty && win.state==winState && win.palette==winPalette && (try Data(contentsOf:rollback.journals.url(1)))==winJournal,"automatic paint rollback never restores the other profile")
        selected=0;_ = try rollback.status();_ = try rollback.restore(expectedProfile:0)
        selected=1;_ = try rollback.status();_ = try rollback.restore(expectedProfile:1)
    }
    for switchProbe in 1...5 {
        let mac=Board(),win=Board();win.profile=1;var selected=0,probes=0,injecting=false
        var writes=[UInt8]()
        let wake=Air75Device(backupURL:directory.appendingPathComponent("scoped-startup-\(switchProbe).json"),testExchange:{frame in
            if injecting && frame[1]==0xa0 {probes+=1;if probes==switchProbe {selected=1}}
            if injecting && [UInt8(0xd6),0xd8,0xf5].contains(frame[1]) {writes.append(frame[7])}
            return try (selected==0 ? mac:win).exchange(frame)
        })
        _ = try wake.connect();let original=win.state;injecting=true
        do {_ = try wake.armConnectionWake(expectedProfile:0);throw failure("SELF_TEST","stale startup accepted")}
        catch let error as BridgeError {try check(error.code=="LIGHTING_PROFILE_CHANGED" || error.code=="RESTORE_REQUIRED","startup profile switch rejected")}
        try check(writes.allSatisfy{$0==0} && win.state==original,"startup cannot mutate a different profile")
        injecting=false;selected=1;_ = try wake.status();writes.removeAll();injecting=true
        do {_ = try wake.acquireBoardSleepLease(expectedProfile:0);throw failure("SELF_TEST","stale sleep acquisition accepted")}
        catch let error as BridgeError {try check(error.code=="LIGHTING_PROFILE_CHANGED","sleep lease is fenced before F5")}
        try check(writes.isEmpty,"wrong-profile startup sleep lease sends no writes")
    }
    // Old journals omit lightingProfile: that means Mac, even if a later
    // failed probe observes Win. Rollback, disconnect and exit must retain both
    // originals and never turn a failed Mac operation into a verified Win one.
    for ending in ["scoped", "disconnect", "shutdown"] {
        let mac=Board(),win=Board();win.profile=1
        var selected:UInt8=0,faultArmed=false,enteredWake=false,d5Failed=false
        var writes=[UInt8]()
        func exchange(_ frame:[UInt8]) throws -> [UInt8] {
            if faultArmed && selected==0 && frame[1]==0xd6 {enteredWake=true}
            if enteredWake && frame[1]==0xa0 {selected=1}
            if enteredWake && selected==1 && frame[1]==0xd5 && !d5Failed {
                d5Failed=true;throw failure("HID_TIMEOUT","isolated first read on new profile")
            }
            if faultArmed && [UInt8(0xd6),0xd8,0xf5].contains(frame[1]) {writes.append(frame[7])}
            return try (selected==0 ? mac:win).exchange(frame)
        }
        let url=directory.appendingPathComponent("legacy-profile-\(ending).json")
        let seed=Air75Device(backupURL:url,testExchange:exchange)
        _ = try seed.connect();_ = try seed.arm();selected=1;_ = try seed.status();_ = try seed.arm()
        let winState=win.state,winPalette=win.palette,winURL=seed.journals.url(1),macURL=seed.journals.url(0)
        let winBytes=try Data(contentsOf:winURL)
        var legacy=try seed.journals.read(macURL,serial:"self-test");legacy.lightingProfile=nil
        let macBytes=try JSONEncoder().encode(legacy);try macBytes.write(to:macURL)
        selected=0
        let device=Air75Device(backupURL:url,testExchange:exchange)
        _ = try device.connect();faultArmed=true
        do {
            _ = try device.armConnectionWake(expectedProfile:ending=="scoped" ? 0:nil)
            throw failure("SELF_TEST","legacy profile startup accepted")
        } catch let error as BridgeError {
            try check(error.code=="LIGHTING_PROFILE_CHANGED" || error.code=="RESTORE_REQUIRED","legacy wake cannot report successful wrong-profile recovery")
            if ending != "scoped" {try check(error.message.contains(macURL.path),"legacy rollback diagnostic retains the original Mac path")}
        }
        try check(enteredWake && (ending=="scoped" || d5Failed),"legacy startup reaches the cross-profile failure")
        if ending=="disconnect" {
            let result=try device.disconnect(),restoration=result["restoration"] as? [String:Any]
            try check(restoration?["verified"] as? Bool==false && restoration?["backupPath"] as? String==macURL.path,"disconnect defers the legacy Mac record with its original path")
        } else if ending=="shutdown" {
            try check(!device.shutdown(),"exit preserves unverified legacy recovery")
        }
        try check(writes.allSatisfy{$0==0} && win.state==winState && win.palette==winPalette,"legacy recovery never mutates Win")
        try check((try Data(contentsOf:macURL))==macBytes && (try Data(contentsOf:winURL))==winBytes,"legacy failure keeps both profile records byte-identical")
    }
    // An existing ordinary canvas owns its main lease independently. Side
    // errors may restore side fields only, never disarm or overwrite its RGB.
    for failedRestores in [0,1] {
        let ordinary=Board();var failures=0
        let shared=Air75Device(backupURL:directory.appendingPathComponent("shared-side-\(failedRestores).json"),testExchange:{frame in
            if failures>0 && frame[1]==0xd6 && frame[5]==9 {failures-=1;throw failure("HID_TIMEOUT","synthetic side timeout")}
            return try ordinary.exchange(frame)
        })
        _ = try shared.connect();_ = try shared.arm()
        var frame=[UInt8](repeating:0,count:252);frame.replaceSubrange(0..<3,with:[41,82,123])
        _ = try shared.paint(frame,verify:true)
        let main=Array(ordinary.state.prefix(9)),palette=ordinary.palette,journal=try Data(contentsOf:shared.backupURL)
        failures=1+failedRestores
        do {_ = try shared.setSide(color:[29,95,185],brightness:47);throw failure("SELF_TEST","accepted side failure")}
        catch let error as BridgeError {try check(error.code == (failedRestores==0 ? "HID_TIMEOUT":"RESTORE_REQUIRED"),"side rollback reports its real result")}
        try check(shared.armed && Array(ordinary.state.prefix(9))==main && ordinary.palette==palette,"side failure never changes ordinary main output or armed owner")
        try check(try Data(contentsOf:shared.backupURL)==journal,"side error preserves the original main recovery journal")
        _ = try shared.restoreSide()
        try check(shared.armed && shared.recoveryPending && ordinary.palette==palette,"successful side cleanup also leaves main owner intact")
        _ = try shared.restore()
    }
    do {
        let mac=Board(),win=Board();win.profile=1;var selected:UInt8=0
        let switched=Air75Device(backupURL:directory.appendingPathComponent("returned-side.json"),testExchange:{frame in try (selected==0 ? mac:win).exchange(frame)})
        _ = try switched.connect();let macSide=Array(mac.state[9..<17]),winSide=Array(win.state[9..<17])
        _ = try switched.setSide(color:[29,95,185],brightness:47);mac.state[1]=25
        let record=try switched.journals.read(switched.backupURL,serial:"self-test")
        try check(record.schema==2 && record.sideOnly==true,"side journal uses schema 2, which legacy schema-1 readers reject")
        selected=1;_ = try switched.status();_ = try switched.setSide(color:[70,110,90],brightness:40);win.state[1]=33
        selected=0;let macStatus=try switched.status()
        try check(macStatus["sideRecoveryPending"] as? Bool == true && switched.deferredProfiles == [1],"return exposes this profile's dormant side lease without consuming the other")
        _ = try switched.restoreSide()
        try check(mac.state[1]==25 && Array(mac.state[9..<17])==macSide,"returned Mac side restoration preserves current main settings")
        _ = try switched.setSide(color:[100,10,10],brightness:30);_ = try switched.restoreSide()
        selected=1;let winStatus=try switched.status()
        try check(winStatus["sideRecoveryPending"] as? Bool == true,"Win recovery remains separately available")
        _ = try switched.restoreSide()
        try check(win.state[1]==33 && Array(win.state[9..<17])==winSide && !switched.recoveryPending && switched.deferredProfiles.isEmpty,"both profile journals recover only their own side fields")
    }
    // A side command belongs to the worker's observed profile, including its
    // first-ever write when no journal exists yet. Check every preflight edge.
    for switchProbe in 1...5 {
        let mac=Board(),win=Board();win.profile=1;var selected=0,probes=0,inject=false
        var sideWrites=0
        let scoped=Air75Device(backupURL:directory.appendingPathComponent("first-side-profile-\(switchProbe).json"),testExchange:{frame in
            if inject && frame[1]==0xa0 {probes+=1;if probes==switchProbe {selected=1}}
            if frame[1]==0xd6 {sideWrites+=1}
            return try (selected==0 ? mac:win).exchange(frame)
        })
        _ = try scoped.connect();let macState=mac.state,winState=win.state;inject=true
        do {_ = try scoped.setSide(color:[111,158,133],brightness:47,expectedProfile:0);throw failure("SELF_TEST","stale first profile write was accepted")}
        catch let error as BridgeError {try check(error.code=="LIGHTING_PROFILE_CHANGED","profile-fenced side command rejects transition at preflight \(switchProbe)")}
        try check(sideWrites==0 && mac.state==macState && win.state==winState,"stale first side observation never writes either profile")
        inject=false;_ = try scoped.status()
        _ = try scoped.setSide(color:[29,95,185],brightness:47,expectedProfile:1)
        try check(sideWrites==1 && Array(win.state[14..<17])==[29,95,185],"fresh new-profile observation can acquire its own side lease")
        _ = try scoped.restoreSide(expectedProfile:1)
    }
    // Production side leases: independent main adjustments survive every
    // release path. This board is an in-memory transport, never real HID.
    for end in ["off", "disconnect", "shutdown", "reconnect", "rollback", "promote", "wake"] {
        let sideBoard = Board()
        var failSideWrite = false
        let base = directory.appendingPathComponent("side-scope-\(end).json")
        let sideDevice = Air75Device(backupURL:base,testExchange:{ frame in
            if failSideWrite && frame[1] == 0xd6 {
                failSideWrite = false
                throw failure("HID_TIMEOUT", "simulated one failed side write")
            }
            return try sideBoard.exchange(frame)
        })
        _ = try sideDevice.connect()
        let originalSide = Array(sideBoard.state[9..<17]), originalPalette = sideBoard.palette
        _ = try sideDevice.setSide(color:[29,95,185],brightness:47)
        try check(try sideDevice.journals.read(sideDevice.backupURL,serial:"self-test").sideOnly == true,
                  "side operation durably owns only side state")
        sideBoard.state[1] = 25
        switch end {
        case "off": _ = try sideDevice.restoreSide(); _ = try sideDevice.disconnect()
        case "disconnect": _ = try sideDevice.disconnect()
        case "shutdown": try check(sideDevice.shutdown(), "side-only shutdown succeeds")
        case "reconnect":
            sideDevice.didRemove()
            let recovered = Air75Device(backupURL:base,testExchange:sideBoard.exchange)
            _ = try recovered.connect(); _ = try recovered.restore()
            try check(!recovered.recoveryPending,"restarted side journal completes")
        case "rollback":
            failSideWrite = true
            do { _ = try sideDevice.setSide(color:[100,10,10],brightness:30);throw failure("SELF_TEST","failed side write accepted") }
            catch let error as BridgeError {try check(error.code=="HID_TIMEOUT","failed side mutation rolls back its zone only")}
        case "promote":
            _ = try sideDevice.arm()
            try check(try sideDevice.journals.read(sideDevice.backupURL,serial:"self-test").sideOnly != true,"main acquisition creates a new whole lease")
            _ = try sideDevice.restore()
        default: _ = try sideDevice.armConnectionWake(); _ = try sideDevice.restore()
        }
        try check(sideBoard.state[1] == 25,"\(end) preserves user's newer main brightness")
        try check(Array(sideBoard.state[9..<17]) == originalSide,"\(end) restores original side fields")
        if end == "promote" || end == "wake" {
            try check(S4.renderedCustomColors(sideBoard.palette,firmware:sideBoard.firmware) == S4.renderedCustomColors(originalPalette,firmware:sideBoard.firmware),"\(end) preserves rendered custom palette after normal main-zone acquisition")
        } else {try check(sideBoard.palette == originalPalette,"\(end) leaves exact main palette untouched")}

        if end != "reconnect" {try check(!sideDevice.recoveryPending,"\(end) finishes side journal without later main restoration")}
    }
    let board = Board()
    let device = Air75Device(backupURL:directory.appendingPathComponent("original.json"),testExchange:board.exchange)
    let connection = try device.connect()
    try check((connection["capabilities"] as? [String:Any])?["connectionWake"] as? Bool == true,
              "verified exact Air firmware advertises native connection-wake preparation")
    let originalState = board.state, originalPalette = S4.renderedCustomColors(board.palette,firmware:board.firmware)
    board.clearEvidence()
    var originalDurableBeforeRGB = false
    board.beforeFirstRGB = {
        let durable = try device.journals.read(device.backupURL,serial:"self-test")
        originalDurableBeforeRGB = durable.state == originalState && durable.customColors != nil
    }
    let captured = try device.armConnectionWake()
    try check(originalDurableBeforeRGB,
              "fresh wake durably saves original state and custom palette before the first D8")
    try check(captured["transition"] as? String == "capturedOriginal" && captured["quietPreparation"] as? Bool == false && captured["darkBeforeCapture"] as? Bool == false,
              "fresh capture truthfully reports that no independent dark gate exists")
    try check(captured["sideMuted"] as? Bool == true && captured["armed"] as? Bool == true && device.armed,
              "wake arms only after its side-mute and complete blackout verify")
    try check(board.mutations.first == 0xd6 && board.stateAfterMutation.first?[10] == 0 &&
              board.visibleAfterMutation.allSatisfy { $0.suffix(60).allSatisfy { $0 == 0 } },
              "fresh capture mutes every side LED in the first D6 and keeps it dark through every D8")
    try check(board.visibleAfterMutation.first?.prefix(252).contains(where:{$0 != 0}) == true &&
              board.rendered().allSatisfy({$0 == 0}) && board.rgbReads == 18,
              "fresh path acknowledges its exposed palette, then verifies all 104 LEDs black")
    let originalBytes = try Data(contentsOf:device.backupURL)
    let originalRecord = try device.journals.read(device.backupURL,serial:"self-test")
    try check(originalRecord.state == originalState && S4.renderedCustomColors(originalRecord.customColors!,firmware:board.firmware) == originalPalette,
              "wake preserves the original persistent custom palette without replacing its baseline")
    let writesBeforeUnchanged = board.mutations.count
    _ = try device.paint([UInt8](repeating:0,count:252),verify:false)
    try check(board.mutations.count == writesBeforeUnchanged,
              "verified native black frame seeds the unchanged-frame cache")
    device.didRemove()
    board.palette = (0..<252).map { UInt8(($0 * 19 + 83) % 256) }
    board.state[0] = 21; board.state[1] = 100
    board.state.replaceSubrange(6..<9,with:[255,255,255])
    board.state[10] = 60; board.state[14] = 255
    board.state[5] = 7; board.state[17] = 7; board.state[21] = 94
    _ = try device.connect(); board.clearEvidence()
    let retained = try device.armConnectionWake()
    try check(retained["transition"] as? String == "retainedOriginal" && retained["quietPreparation"] as? Bool == true && retained["darkBeforeCapture"] as? Bool == true,
              "complete same-identity pending palette takes the dark continuation path")
    try check(board.rgbReads == 6 && (try Data(contentsOf:device.backupURL)) == originalBytes,
              "pending continuation never re-captures or rewrites its complete original journal")
    try check(board.mutations.first == 0xd6 && board.mutations.last == 0xd6 &&
              board.stateAfterMutation.first?[1] == 0 && board.stateAfterMutation.first?[6] == 0 &&
              board.stateAfterMutation.last?[1] == 100 &&
              board.visibleAfterMutation.allSatisfy { $0.count == 312 && $0.allSatisfy { $0 == 0 } },
              "every pending-path D6 and D8 leaves all 104 visible LEDs black, including the final mode21 re-selection")
    let archived = URL(fileURLWithPath:retained["presetHistoryPath"] as? String ?? "")
    try check((try Data(contentsOf:archived)) == originalBytes && board.state[17] == 7 && board.state[21] == 94,
              "pending preparation archives exact original preset history while preserving live keyboard-owned fields")
    _ = try device.restore()
    try check(!device.recoveryPending && S4.ownedStateMatches(originalState,board.state,firmware:board.firmware) &&
              S4.renderedCustomColors(board.palette,firmware:board.firmware) == originalPalette,
              "ordinary restore still recovers the pre-wake main/side settings and original persistent palette")

    let partialBoard = Board()
    let partial = Air75Device(backupURL:directory.appendingPathComponent("partial.json"),testExchange:partialBoard.exchange)
    _ = try partial.connect()
    let partialRecord = LightingBackup(createdAt:"unchanged-original",serial:"self-test",firmware:partialBoard.firmware,
        state:partialBoard.state,renderedColors:partialBoard.rendered(),lightingProfile:0)
    try JSONEncoder().encode(partialRecord).write(to:partial.backupURL)
    let partialResult = try partial.armConnectionWake()
    let completedPartial = try partial.journals.read(partial.backupURL,serial:"self-test")
    try check(partialResult["transition"] as? String == "retainedOriginal" && partialResult["quietPreparation"] as? Bool == false &&
              completedPartial.createdAt == partialRecord.createdAt && completedPartial.state == partialRecord.state && completedPartial.customColors != nil,
              "state-only pending journal gains its palette without deleting or re-sampling its original baseline")
    _ = try partial.restore()

    let sideBoard = Board()
    let sideDevice = Air75Device(backupURL:directory.appendingPathComponent("side-indicator.json"),testExchange:sideBoard.exchange)
    _ = try sideDevice.connect(); let sideOriginalState = sideBoard.state
    sideBoard.sideIndicatorActive = true
    let sideObserved = try sideDevice.armConnectionWake()
    try check(sideObserved["mainBlackVerified"] as? Bool == true && sideObserved["sideIndicatorObserved"] as? Bool == true &&
              sideObserved["allLightsBlack"] as? Bool == false && sideObserved["sideMuted"] as? Bool == true &&
              sideDevice.armed && sideBoard.state[10] == 0 && Array(sideBoard.state[14..<17]) == [0,0,0],
              "a firmware-owned side indication cannot cancel verified black main slots or bypass strict side-zero configuration")
    try check(sideBoard.blackReadFrames == 1,
              "a side-only indication does not cause redundant blackout writes or settling retries")
    var whiteHead = [UInt8](repeating:0,count:252)
    whiteHead.replaceSubrange(0..<3,with:[255,255,255])
    _ = try sideDevice.paint(whiteHead,verify:true)
    try check(sideDevice.armed && sideBoard.rendered()[0] > 0 && sideBoard.rendered()[252] == 17,
              "verified white main-key playback continues while the firmware owns a side indication")
    _ = try sideDevice.restore()
    try check(!sideDevice.recoveryPending && S4.ownedStateMatches(sideOriginalState,sideBoard.state,firmware:sideBoard.firmware),
              "side-indicator observation preserves the normal original-state restoration contract")

    let settlingBoard = Board(); settlingBoard.dirtyBlackReadsRemaining = 2
    let settling = Air75Device(backupURL:directory.appendingPathComponent("settling.json"),testExchange:settlingBoard.exchange)
    _ = try settling.connect()
    let settled = try settling.armConnectionWake()
    try check(settled["mainBlackVerified"] as? Bool == true && settled["allLightsBlack"] as? Bool == true &&
              settlingBoard.blackReadFrames == 3 && settlingBoard.mutations.filter({$0 == 0xd8}).count == 7,
              "two bounded read-only settling observations can verify a delayed main buffer without replaying D8 writes")
    _ = try settling.restore()

    for index in [0,83] {
        let dirtyBoard = Board(); dirtyBoard.dirtyBlackReadsRemaining = -1; dirtyBoard.dirtyMainIndex = index
        let dirty = Air75Device(backupURL:directory.appendingPathComponent("dirty-main-\(index).json"),testExchange:dirtyBoard.exchange)
        _ = try dirty.connect(); let dirtyOriginalState = dirtyBoard.state
        do { _ = try dirty.armConnectionWake(); throw failure("SELF_TEST","nonblack main slot accepted") }
        catch let error as BridgeError { try check(error.code == "COLOR_VERIFY_FAILED",
                                                   "persistently nonblack main slot \(index) fails after diagnostic settling reads") }
        try check(dirtyBoard.blackReadFrames == 3 && !dirty.armed && !dirty.recoveryPending &&
                  S4.ownedStateMatches(dirtyOriginalState,dirtyBoard.state,firmware:dirtyBoard.firmware),
                  "main slot \(index) remains strict, retries are bounded, and the original lighting rolls back")
    }
    let sideConfigBoard = Board(); sideConfigBoard.ignoreSideMute = true
    let sideConfig = Air75Device(backupURL:directory.appendingPathComponent("unverified-side-zero.json"),testExchange:sideConfigBoard.exchange)
    _ = try sideConfig.connect(); let sideConfigOriginalState = sideConfigBoard.state
    do { _ = try sideConfig.armConnectionWake(); throw failure("SELF_TEST","unverified side-zero state accepted") }
    catch let error as BridgeError { try check(error.code == "STATE_VERIFY_FAILED",
                                               "side-pixel tolerance never relaxes the D5 side brightness-zero requirement") }
    try check(!sideConfig.armed && !sideConfig.recoveryPending &&
              S4.ownedStateMatches(sideConfigOriginalState,sideConfigBoard.state,firmware:sideConfigBoard.firmware),
              "a rejected side-zero configuration rolls back before entering main-key playback")

    for mismatch in ["serial","firmware","profile"] {
        let changedBoard = Board()
        let changed = Air75Device(backupURL:directory.appendingPathComponent("mismatch-\(mismatch).json"),testExchange:changedBoard.exchange)
        _ = try changed.connect()
        var record = LightingBackup(createdAt:"retained-mismatch",serial:"self-test",firmware:changedBoard.firmware,
            state:changedBoard.state,renderedColors:changedBoard.rendered(),customColors:changedBoard.palette,lightingProfile:0)
        if mismatch == "serial" { record.serial = "different-physical-board" }
        if mismatch == "firmware" { record.firmware[0] = 24 }
        if mismatch == "profile" { record.lightingProfile = 1 }
        let bytes = try JSONEncoder().encode(record)
        try bytes.write(to:changed.backupURL)
        do { _ = try changed.armConnectionWake(); throw failure("SELF_TEST","mismatched wake accepted") }
        catch let error as BridgeError { try check(error.code != "SELF_TEST", "pending wake rejects a different \(mismatch)") }
        try check(changedBoard.mutations.isEmpty && (try Data(contentsOf:changed.backupURL)) == bytes,
                  "mismatched pending \(mismatch) prevents every write and retains exact original recovery bytes")
    }
    let switchedBoard = Board()
    let switched = Air75Device(backupURL:directory.appendingPathComponent("switched.json"),testExchange:switchedBoard.exchange)
    _ = try switched.connect()
    let switchedRecord = LightingBackup(createdAt:"before-mode-switch",serial:"self-test",firmware:switchedBoard.firmware,
        state:switchedBoard.state,renderedColors:switchedBoard.rendered(),customColors:switchedBoard.palette,lightingProfile:0)
    let switchedBytes = try JSONEncoder().encode(switchedRecord)
    try switchedBytes.write(to:switched.backupURL)
    switchedBoard.clearEvidence()
    // The first A0 is the operation's snapshot. The next two belong to
    // writeStateVerified: its initial ownership check and readState's re-probe.
    switchedBoard.flipProfileOnProbe = 3
    do { _ = try switched.armConnectionWake(); throw failure("SELF_TEST","second A0 profile switch accepted") }
    catch let error as BridgeError { try check(error.code == "LIGHTING_PROFILE_CHANGED",
                                               "a profile flip on writeStateVerified's second A0 stops preparation") }
    try check(switchedBoard.profile == 1 && switchedBoard.mutations.isEmpty &&
              (try Data(contentsOf:switched.journals.url(0))) == switchedBytes &&
              !FileManager.default.fileExists(atPath:switched.journals.url(1).path),
              "the second-probe switch never writes or restores the unowned profile and retains the original journal")

    for firmware: UInt8 in [16,24] {
        let unsupportedBoard = Board(); unsupportedBoard.firmware[0] = firmware
        let unsupported = Air75Device(backupURL:directory.appendingPathComponent("unsupported-\(firmware).json"),testExchange:unsupportedBoard.exchange)
        let status = try unsupported.connect()
        try check((status["capabilities"] as? [String:Any])?["connectionWake"] as? Bool == false,
                  "unqualified Air firmware never advertises the specialized preparation")
        do { _ = try unsupported.armConnectionWake(); throw failure("SELF_TEST","unqualified wake accepted") }
        catch let error as BridgeError { try check(error.code == "CONNECTION_WAKE_UNSUPPORTED" && unsupportedBoard.mutations.isEmpty,
                                                   "unqualified native wake fails before any D6 or D8") }
    }
    for rollbackFails in [false,true] {
        let failedBoard = Board(); failedBoard.failNextRGB = true; failedBoard.failRollback = rollbackFails
        let failed = Air75Device(backupURL:directory.appendingPathComponent("failure-\(rollbackFails).json"),testExchange:failedBoard.exchange)
        _ = try failed.connect(); let before = failedBoard.state
        do { _ = try failed.armConnectionWake(); throw failure("SELF_TEST","failed black write accepted") }
        catch let error as BridgeError {
            try check(error.code == (rollbackFails ? "RESTORE_REQUIRED" : "COLOR_ACK_MISMATCH"),
                      "native black-frame failure uses the existing verified rollback/error contract")
        }
        try check(!failed.armed && failed.recoveryPending == rollbackFails,
                  "failed preparation never exposes an armed producer and retains recovery on rollback failure")
        if rollbackFails {
            let durable = try failed.journals.read(failed.backupURL,serial:"self-test")
            try check(durable.state == before && durable.customColors != nil,
                      "failed rollback retains the original baseline and palette durably")
            failedBoard.rollbackBlocked = false; _ = try failed.restore()
        } else { try check(S4.ownedStateMatches(before,failedBoard.state,firmware:failedBoard.firmware),
                          "successful rollback restores every owned original field") }
    }
}

func testFirmwareUpgradeLifecycle(_ check: (Bool, String) throws -> Void) throws {
    final class Board {
        var firmware: [UInt8] = [16,0,1,170,6,0,0,0]
        var state: [UInt8] = [6,25,4,0,1,0,0,1,64,4,60,0,1,0,255,0,0]
        var rgb = [UInt8](repeating: 20, count: 312)
        var writes = 0
        var rgbPackets = [[UInt8]]()
        var stateWrites = [(address: Int, payload: [UInt8])]()
        var rejectRGBProbe = false
        var rejectStateWrite = false
        var changeRawSpeedAfterPrefix = false
        var mirrorPresetShape = false
        func exchange(_ frame: [UInt8]) throws -> [UInt8] {
            let command = frame[1], length = Int(frame[4])
            let address = Int(frame[5]) | Int(frame[6]) << 8
            var payload: [UInt8]
            switch command {
            case 0xa1: payload = firmware
            case 0xa0: payload = [0,8,4,6,16,2,0,0]
            case 0xd1: payload = [104]
            case 0xd5:
                if mirrorPresetShape { state[5] = state[17] }
                payload = state
            case 0xd2:
                if rejectRGBProbe { throw failure("HID_TIMEOUT", "simulated incomplete read-only probe") }
                var rendered = rgb
                if firmware[0] >= 17 && state[0] == 21 {
                    let value = Int(state[6..<9].max()!) * 200 / 255
                    for i in 0..<252 {
                        let v = Int(rgb[i]) * value / 255
                        rendered[i] = UInt8(i >= 250 ? v * 150 / 255 : v)
                    }
                }
                payload = Array(rendered[address..<(address+length)])
            case 0xd6:
                if rejectStateWrite { throw failure("HID_TIMEOUT", "simulated restore write timeout") }
                writes += 1; payload = Array(frame[8..<(8+length)])
                stateWrites.append((address: address, payload: payload))
                state.replaceSubrange(address..<(address+length), with: payload)
                if mirrorPresetShape && address <= 5 && address + length > 5 { state[17] = state[5] }
                if firmware[0] == 23 && address <= 6 && address + length >= 9 {
                    state.replaceSubrange(6..<9, with: S4.mainColorReadback(Array(state[6..<9])))
                }
                if changeRawSpeedAfterPrefix && address == 0 && length == 17 { state[21] = 93 }
            case 0xd8:
                writes += 1; payload = Array(frame[8..<(8+length)])
                rgbPackets.append(payload)
                for index in stride(from: 0, to: length, by: 4) {
                    let start = Int(payload[index])*3
                    rgb.replaceSubrange(start..<(start+3), with: payload[(index+1)..<(index+4)])
                }
            default: throw failure("SELF_TEST", "Unexpected lifecycle command")
            }
            guard payload.count == length else { throw failure("SELF_TEST", "Incorrect lifecycle response length") }
            var reply = [UInt8](repeating: 0, count: 64)
            reply[0] = 0xaa; reply[1] = command
            reply.replaceSubrange(4..<8, with: frame[4..<8])
            reply.replaceSubrange(8..<(8+length), with: payload)
            reply[3] = S4.checksum(reply)
            return reply
        }
    }
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("nuphylab-upgrade-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let journals = LightingJournals(legacyURL: directory.appendingPathComponent("original.json"))
    let board = Board()
    let device = Air75Device(backupURL: journals.legacyURL, testExchange: { try board.exchange($0) })
    _ = try device.connect(); _ = try device.arm()
    _ = try device.paint(Array(repeating: 8, count: 252), verify: true)
    let oldJournal = try Data(contentsOf: journals.url(0))
    try check(device.ownsChanges, "old session owns its actual mutations before upgrade")
    board.firmware = [23,0,1,170,6,0,0,0]
    board.state = [22,75,2,0,0,3,0,190,174,4,60,2,1,0,255,0,0,3,24,48,96,2]
    board.state.replaceSubrange(6..<9, with: S4.mainColorReadback(Array(board.state[6..<9])))
    // Use exact inverse representatives so the fixture can check both raw
    // palette restoration and the rendered-readback quantization path.
    board.rgb = try S4.paletteFromRendered(S4.renderedCustomColors((0..<252).map {UInt8($0 % 251)}, firmware: board.firmware), firmware: board.firmware) + Array(repeating: 0, count: 60)
    let upgradedState = board.state, upgradedRGB = board.rgb, priorWrites = board.writes
    do { _ = try device.restore(); throw failure("SELF_TEST", "cross-firmware live restore was accepted") }
    catch let error as BridgeError { try check(error.code == "BACKUP_FIRMWARE_MISMATCH", "upgrade stops stale owned restoration") }
    try check(board.writes == priorWrites && (try Data(contentsOf: journals.url(0))) == oldJournal,
              "blocked restore writes nothing and preserves the original journal")
    board.rejectRGBProbe = true
    let incomplete=try device.connect()
    try check(incomplete["readOnly"] as? Bool == true && incomplete["protocolReady"] as? Bool == false && incomplete["errorCode"] as? String == "HID_TIMEOUT",
              "incomplete reconnect retains firmware identity without enabling control")
    try check(device.ownsChanges && (try Data(contentsOf: journals.url(0))) == oldJournal,
              "failed probe cannot retire ownership or archive the original")
    board.rejectRGBProbe = false
    let reconnected = try device.connect()
    try check(reconnected["recoveryPending"] as? Bool == false && !device.ownsChanges,
              "same-process verified reconnect retires old-firmware ownership")
    let history = try FileManager.default.contentsOfDirectory(at: directory.appendingPathComponent("firmware-recovery-history"), includingPropertiesForKeys: nil)
    try check(history.count == 1 && (try Data(contentsOf: history[0])) == oldJournal,
              "same-process upgrade archives the exact old journal once")
    try check(board.writes == priorWrites && board.state == upgradedState && board.rgb == upgradedRGB,
              "firmware transition never writes the old schema into the new board")
    _ = try device.arm()
    board.rgbPackets.removeAll()
    var animated = [UInt8](repeating: 32, count: 252)
    _ = try device.paint(animated, verify: false)
    try check(board.rgbPackets.count == 7 && board.rgbPackets.flatMap { $0 }.count == 336,
              "first paint after arm sends all 84 LEDs and validates readback")
    board.rgbPackets.removeAll()
    for index in [0,1,12,13,26,52,83] { animated[index*3] = 64 }
    _ = try device.paint(animated, verify: false)
    try check(board.rgbPackets.count == 1 && stride(from: 0, to: 28, by: 4).map { board.rgbPackets[0][$0] } == [0,1,12,13,26,52,83],
              "sparse frame sends actual changed LED indices in one acknowledged packet")
    try check(Array(try device.readRGB().prefix(252)) == S4.renderedCustomColors(animated, firmware: board.firmware),
              "delta output preserves all unchanged LED values")
    board.rgbPackets.removeAll(); _ = try device.paint(animated, verify: false)
    try check(board.rgbPackets.isEmpty, "unchanged frame sends no D8")
    _ = try device.paint(animated, verify: true)
    try check(board.rgbPackets.count == 7, "explicit verification resends a full frame even when unchanged")
    board.firmware[6] = 124; board.firmware[7] = 124
    let restored = try device.restore()
    try check(restored["verified"] as? Bool == true && board.state == upgradedState && board.rgb == upgradedRGB,
              "new session preserves the entire new state and original custom palette")
    let status = try device.status()
    try check((status["capabilities"] as? [String: Any])?["perKey"] as? Bool == true,
              "reserved A1 changes do not invalidate a verified protocol")
    _ = try device.arm(); let sameFirmwareJournal = try Data(contentsOf: journals.url(0))
    device.didRemove()
    let sameFirmwareReconnect = try device.connect()
    try check(sameFirmwareReconnect["recoveryPending"] as? Bool == true && device.ownsChanges &&
              (try Data(contentsOf: journals.url(0))) == sameFirmwareJournal,
              "ordinary unplug/reconnect retains same-firmware recovery instead of archiving it")
    _ = try device.restore()
    board.state = [21,40,2,0,1,3,64,128,192,4,60,2,1,0,255,0,0,3,24,48,96,2]
    board.state.replaceSubrange(6..<9, with: S4.mainColorReadback(Array(board.state[6..<9])))
    board.rgb = (0..<312).map { UInt8(($0 * 73) % 256) }
    let dimState = board.state, dimRendered = try device.readRGB()
    _ = try device.arm(); _ = try device.paint(Array(repeating: 15, count: 252), verify: true)
    _ = try device.restore()
    try check(board.state == dimState && (try device.readRGB()) == dimRendered,
              "quantized palette candidates restore the exact original dimmed custom output")
    // Capture from the replacement 1.0.23.6 board: NuPhyIO tolerates its
    // out-of-range readback speed. It must survive a full lighting lifecycle.
    board.state = [6,100,2,0,1,6,0,9,255,4,60,2,1,0,255,0,0,6,94,94,94,94]
    let rawPresetState = board.state
    board.mirrorPresetShape = true
    let rawPresetPalette = S4.renderedCustomColors(Array(board.rgb.prefix(252)), firmware: board.firmware)
    _ = try device.connect(); _ = try device.arm()
    let rawRecord = try journals.read(journals.url(0), serial: "self-test")
    try check(rawRecord.state == rawPresetState, "journal preserves unnormalized preset readback")
    _ = try device.paint(Array(repeating: 48, count: 252), verify: true)
    try check(board.state.suffix(5) == rawPresetState.suffix(5), "playback leaves all five preset bytes untouched")
    _ = try device.restore()
    try check(board.state == rawPresetState && S4.renderedCustomColors(Array(board.rgb.prefix(252)), firmware: board.firmware) == rawPresetPalette,
              "restore retains raw preset state and prior rendered custom palette")
    _ = try device.arm()
    let unplugJournal = try Data(contentsOf: journals.url(0))
    device.didRemove()
    // Model a board returning with changed writable preset fields after an
    // unexpected USB removal; the original speed remains an opaque readback.
    board.state.replaceSubrange(17..<21, with: [3,10,20,30])
    let unplugReconnect = try device.connect()
    try check(unplugReconnect["recoveryPending"] as? Bool == true &&
              (try Data(contentsOf: journals.url(0))) == unplugJournal,
              "unexpected unplug preserves the exact recovery journal on reconnect")
    board.stateWrites.removeAll()
    let keptPreset = Array(board.state.suffix(5))
    let scopedRestore = try device.restore()
    try check(S4.ownedStateMatches(rawPresetState, board.state, firmware: board.firmware) && board.state[5] == keptPreset[0] && Array(board.state.suffix(5)) == keptPreset && !device.recoveryPending,
              "unplug recovery restores owned fields and preserves the keyboard's current preset")
    try check(board.stateWrites.allSatisfy { $0.address == 0 && $0.payload.count == 17 },
              "no restoration write includes an unowned preset field")
    let historyURL = URL(fileURLWithPath: scopedRestore["presetHistoryPath"] as? String ?? "")
    try check((scopedRestore["presetParametersPreserved"] as? Bool) == true && (try Data(contentsOf: historyURL)) == unplugJournal,
              "scoped recovery reports preservation and archives the exact original bytes")
    _ = try device.arm()
    let changedSpeedJournal = try Data(contentsOf: journals.url(0))
    board.state[21] = 93
    let speedRestore = try device.restore()
    try check(S4.ownedStateMatches(rawPresetState, board.state, firmware: board.firmware) && board.state[21] == 93 && !device.recoveryPending,
              "changed opaque speed cannot permanently block a verified owned-field restoration")
    try check((try Data(contentsOf: URL(fileURLWithPath: speedRestore["presetHistoryPath"] as? String ?? ""))) == changedSpeedJournal,
              "changed opaque speed keeps the entire original journal as history")
    _ = try device.arm(); _ = try device.paint(Array(repeating: 64, count: 252), verify: true)
    _ = try device.restore()
    try check(!device.recoveryPending, "new playback works after recovering the previously blocked journal")
    board.state = rawPresetState
    _ = try device.arm()
    board.state[17] = 3
    let midWriteJournal = try Data(contentsOf: journals.url(0))
    board.stateWrites.removeAll(); board.changeRawSpeedAfterPrefix = true
    let midWriteRestore = try device.restore()
    try check(board.state[21] == 93 && board.state[17] == 3 && !device.recoveryPending &&
              board.stateWrites.allSatisfy { $0.address == 0 && $0.payload.count == 17 },
              "volatile preset readback during writes cannot block owned-field verification")
    try check((try Data(contentsOf: URL(fileURLWithPath: midWriteRestore["presetHistoryPath"] as? String ?? ""))) == midWriteJournal,
              "mid-write drift still preserves the exact original backup")
    board.changeRawSpeedAfterPrefix = false
    board.state = rawPresetState
    _ = try device.arm()
    let failedArchiveJournal = try Data(contentsOf: journals.url(0))
    board.state[21] = 93
    let historyDirectory = directory.appendingPathComponent("preset-recovery-history")
    let temporarilyHeldHistory = directory.appendingPathComponent("held-preset-history")
    try FileManager.default.moveItem(at: historyDirectory, to: temporarilyHeldHistory)
    try Data("not a directory".utf8).write(to: historyDirectory)
    let writesBeforeArchiveFailure = board.writes
    do { _ = try device.restore(); throw failure("SELF_TEST", "recovery continued without durable history") }
    catch let error as BridgeError { throw error }
    catch { /* Expected archive-directory failure before hardware mutation. */ }
    try check(board.writes == writesBeforeArchiveFailure && (try Data(contentsOf: journals.url(0))) == failedArchiveJournal,
              "archive failure retains the active original and prevents all recovery writes")
    try FileManager.default.removeItem(at: historyDirectory)
    try FileManager.default.moveItem(at: temporarilyHeldHistory, to: historyDirectory)
    _ = try device.restore()
    try check(!device.recoveryPending, "recovery retries after durable archival becomes available")
    board.state = rawPresetState
    _ = try device.arm()
    let disconnectJournal = try Data(contentsOf: journals.url(0))
    board.rejectStateWrite = true
    let disconnected = try device.disconnect()
    try check(disconnected["connected"] as? Bool == false && disconnected["armed"] as? Bool == false,
              "failed restoration must still release the connection")
    try check(disconnected["recoveryPending"] as? Bool == true && (try Data(contentsOf: journals.url(0))) == disconnectJournal,
              "failed disconnect restoration retains the exact recovery journal")
    try check(disconnected["unsafeWritesNeeded"] as? Bool == true && disconnected["functionKeyRecoveryPending"] as? Bool == false,
              "failed disconnect never hides an owned mutation behind an omitted or false flag")
    board.rejectStateWrite = false
    _ = try device.connect(); _ = try device.restore()
    try check(board.state == rawPresetState && !device.recoveryPending,
              "a later explicit reconnect completes deferred restoration")
    try check(device.shutdown(), "upgraded session shuts down with all owned state restored")
    // A fresh helper must recover old journals, not just a live in-memory lease.
    board.state = rawPresetState
    _ = try device.connect(); _ = try device.arm()
    let restartJournal = try Data(contentsOf: journals.url(0))
    device.didRemove(); board.state[21] = 92
    let relaunched = Air75Device(backupURL: journals.legacyURL, testExchange: board.exchange)
    let relaunchedConnection = try relaunched.connect()
    try check(relaunchedConnection["recoveryPending"] as? Bool == true, "restart discovers an old pending journal")
    let restartedRestore = try relaunched.restore()
    try check(board.state[21] == 92 && !relaunched.recoveryPending &&
              (try Data(contentsOf: URL(fileURLWithPath: restartedRestore["presetHistoryPath"] as? String ?? ""))) == restartJournal,
              "restart recovers a stale opaque preset conflict without deleting its original")
    _ = try relaunched.arm(); _ = try relaunched.paint(Array(repeating: 80, count: 252), verify: true)
    _ = try relaunched.restore()
    try check(relaunched.shutdown(), "fresh helper plays and shuts down after journal recovery")

}

func testKickLifecycle(_ check: (Bool,String) throws -> Void) throws {
    final class Board {
        var state: [UInt8] = [6,50,2,0,1,0,0,5,128,0,60,2,0,0,255,0,0]
        var colors = (0..<255).map { UInt8($0 % 127) }
        var columns: UInt8 = 15
        var version: UInt8 = 15
        var profile: UInt8 = 0
        var writes = 0
        var indices = [UInt8]()
        func exchange(_ frame: [UInt8]) throws -> [UInt8] {
            let command = frame[1], length = Int(frame[4]), address = Int(frame[5]) | Int(frame[6]) << 8
            var payload: [UInt8]
            switch command {
            case 0xa1: payload = [version,0,4,170,6,0,0,0]
            case 0xa0: payload = [profile,8,4,6,columns,130,0,0]
            case 0xd1: payload = [85]
            case 0xd5: payload = state
            case 0xd2: payload = Array(colors[address..<(address+length)])
            case 0xd6:
                writes += 1; payload = Array(frame[8..<(8+length)])
                state.replaceSubrange(address..<(address+length),with:payload)
            case 0xd8:
                guard version == 18 else { throw failure("SELF_TEST","D8 sent to old Kick firmware") }
                writes += 1; payload = Array(frame[8..<(8+length)])
                for offset in stride(from: 0,to: length,by: 4) {
                    let index = payload[offset]
                    guard index < 80 else { throw failure("SELF_TEST","Kick write addressed a side/nonexistent key") }
                    indices.append(index)
                    colors.replaceSubrange(Int(index)*3..<(Int(index)*3+3),with:payload[(offset+1)..<(offset+4)])
                }
            default: throw failure("SELF_TEST","Unexpected Kick transaction")
            }
            guard payload.count == length else { throw failure("SELF_TEST","Kick response size mismatch") }
            var reply = [UInt8](repeating:0,count:64)
            reply[0] = 0xaa; reply[1] = command
            reply.replaceSubrange(4..<8,with:frame[4..<8]); reply.replaceSubrange(8..<(8+length),with:payload)
            reply[3] = S4.checksum(reply); return reply
        }
    }
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("nuphylab-kick-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
    defer { try? FileManager.default.removeItem(at:directory) }
    let base = directory.appendingPathComponent("original.json")
    let oldAirBytes = Data("existing AIR restoration remains untouched".utf8)
    try oldAirBytes.write(to:base)
    let board = Board(), originalState = Board().state, originalColors = Board().colors
    let device = Air75Device(backupURL:base,testModel:.kick75,testExchange:{try board.exchange($0)})
    let identification = try device.connect()
    try check(identification["modelId"] as? String == "kick75" && device.ledCount == 85,"Kick USB profile selects 80+5 LEDs")
    try check(device.journals.legacyURL != base && !device.recoveryPending,"Kick never picks up a pending AIR record")
    do { _ = try device.arm(); throw failure("SELF_TEST","old Kick firmware entered unsupported custom mode") }
    catch let e as BridgeError { try check(e.code == "PER_KEY_UNSUPPORTED" && board.writes == 0 && !device.recoveryPending,"old Kick rejects per-key requests before backup or write") }
    _ = try device.nativeLighting(["mode":3,"brightness":1,"color":"#400000"])
    let kickRecord = try device.journals.read(device.backupURL,serial:"self-test")
    try check(kickRecord.productID == 0x1026 && kickRecord.renderedColors.count == 255,"Kick native effects retain a durable model-specific original")
    do {
        _ = try LightingJournals(legacyURL:base).read(device.backupURL,serial:"self-test")
        throw failure("SELF_TEST","AIR journal reader accepted a Kick record")
    } catch let e as BridgeError { try check(e.code == "INVALID_BACKUP","cross-model restoration record rejected") }
    try check(Array(board.state.suffix(8)) == Array(originalState.suffix(8)) && board.indices.isEmpty,"Kick main effect preserves every side field and sends no D8")
    _ = try device.restore()
    try check(board.state == originalState && board.colors == originalColors && !device.recoveryPending,"Kick native effect restores every saved field")
    try check(try Data(contentsOf:base) == oldAirBytes,"AIR journal survives Kick connect/play/restore byte for byte")
    board.columns = 16; let priorWrites = board.writes
    let unsupported=try device.connect()
    try check(unsupported["identified"] as? Bool == true && unsupported["readOnly"] as? Bool == true && unsupported["errorCode"] as? String == "UNSUPPORTED_PROTOCOL" && board.writes == priorWrites,"cross-model geometry retains identity but fails before mutation")
    try check(USBKeyboardModel.identify(vendor:0x19f5,product:0x1027) == .kick75 && USBKeyboardModel.identify(vendor:0x19f5,product:0x1028) == .air75,"production and legacy Kick USB IDs stay distinct from AIR")
    try check(S4.renderedCustomColors([255,128,64],firmware:[15,0,4,170,6,0,0,0],model:.kick75) == [255,128,64],"Kick does not inherit AIR quantization or the last-LED colour special case")
    _ = try device.disconnect()
    let latest = Board(); latest.version = 18
    let upgraded = Air75Device(backupURL:base,testModel:.kick75,testExchange:{try latest.exchange($0)})
    let identified = try upgraded.connect()
    try check((identified["capabilities"] as? [String:Any])?["perKey"] as? Bool == true,"qualified Kick 4.0.18.6 exposes its D8 capability")
    try check((identified["capabilities"] as? [String:Any])?["connectionWake"] as? Bool == true,"qualified Kick exposes connection wake")
    try check((identified["capabilities"] as? [String:Any])?["boardSleepLease"] as? Bool == true,"qualified Kick exposes its independently inspected sleep control")
    _ = try upgraded.armConnectionWake()
    try check(latest.colors.prefix(240).allSatisfy{$0 == 0},"Kick wake starts with a verified black main palette")
    _ = try upgraded.restore()
    try check(latest.state == originalState && latest.colors == originalColors && !upgraded.recoveryPending,"Kick wake restores its exact original state and palette")
    _ = try upgraded.arm()
    let captured = try upgraded.journals.read(upgraded.backupURL,serial:"self-test")
    try check(captured.customColors == Array(originalColors.prefix(240)),"new Kick captures its global original palette before any D8 write")
    let paint = (0..<252).map {UInt8($0 % 251)}
    _ = try upgraded.paint(paint,verify:true)
    try check(Set(latest.indices) == Set(UInt8(0)...UInt8(79)) && Array(latest.colors.prefix(240)) == Array(paint.prefix(240)),"new Kick sends 80 exact RGB key records from the persistent 84-slot canvas")
    try check(Array(latest.colors.suffix(15)) == Array(originalColors.suffix(15)),"Kick per-key output preserves all five side lights")
    latest.profile = 1; _ = try upgraded.status(); let writesBeforeProfile = latest.writes
    do { _ = try upgraded.arm(); throw failure("SELF_TEST","second profile leased an already leased global palette") }
    catch let e as BridgeError { try check(e.code == "RECOVERY_REQUIRED" && latest.writes == writesBeforeProfile,"global Kick palette cannot leak into another profile baseline") }
    latest.profile = 0; _ = try upgraded.status(); _ = try upgraded.restore()
    try check(latest.colors == originalColors && latest.state == originalState && !upgraded.recoveryPending,"new Kick restores the exact original global palette and current-profile state")
    latest.state[0] = 21; latest.state[1] = 37
    let dimmed = latest.state
    _ = try upgraded.arm(); _ = try upgraded.paint(Array(repeating:9,count:252),verify:true); _ = try upgraded.restore()
    try check(latest.state == dimmed && latest.colors == originalColors,"Kick raw custom rendering can restore a dimmed mode21 baseline without the AIR legacy restriction")
    _ = try upgraded.disconnect()

}

// Model-parametric transport fixtures: no HID device is opened by these checks.
func testAdditionalModelLifecycles(_ check: (Bool,String) throws -> Void) throws {
    final class Board {
        let model:USBKeyboardModel
        var firmware:[UInt8]
        var state:[UInt8] = [6,50,2,0,1,0,0,5,128,0,60,2,0,0,255,0,0]
        var colors:[UInt8]
        var writes=0, profile:UInt8=0
        var indices=Set<Int>()
        init(_ model:USBKeyboardModel) {
            self.model=model
            let v=model.qualifiedFirmware.split(separator:".").map{UInt8($0)!}
            firmware=[v[2],v[1],v[0],170,v[3],0,0,0]
            colors=(0..<(model.totalCount*3)).map{UInt8($0 % 127)}
        }
        func exchange(_ frame:[UInt8]) throws -> [UInt8] {
            let cmd=frame[1],n=Int(frame[4]),address=Int(frame[5]) | Int(frame[6]) << 8
            var payload:[UInt8]
            switch cmd {
            case 0xa1:payload=firmware
            case 0xa0:payload=[profile,8,4,model.rows,model.columns,UInt8(128+model.extraKeys),0,0]
            case 0xd1:payload=[UInt8(model.totalCount)]
            case 0xd5:payload=state;payload[5]=UInt8(writes % 255);payload[13]=UInt8((writes+19) % 255)
            case 0xd2:payload=Array(colors[address..<(address+n)])
            case 0xb1,0xb2:payload=Array(repeating:0,count:n)
            case 0xd6:
                writes+=1;payload=Array(frame[8..<(8+n)])
                for i in 0..<n where ![5,13].contains(address+i) {state[address+i]=payload[i]}
            case 0xd8:
                writes+=1;payload=Array(frame[8..<(8+n)])
                for offset in stride(from:0,to:n,by:4) {
                    let i=Int(payload[offset])
                    guard i<model.keyCount else {throw failure("SELF_TEST","D8 touched non-key slot")}
                    indices.insert(i)
                    // D2 compacts the immutable firmware matrix map.
                    guard let logical=model.rgbWriteIndices.firstIndex(of:i) else {throw failure("SELF_TEST","unknown physical RGB address")}
                    colors.replaceSubrange(logical*3..<(logical*3+3),with:payload[(offset+1)..<(offset+4)])
                }
            default:throw failure("SELF_TEST","Unexpected model fixture command")
            }
            guard payload.count==n else {throw failure("SELF_TEST","Model fixture reply size")}
            var reply=[UInt8](repeating:0,count:64);reply[0]=0xaa;reply[1]=cmd
            reply.replaceSubrange(4..<8,with:frame[4..<8]);reply.replaceSubrange(8..<(8+n),with:payload)
            reply[3]=S4.checksum(reply);return reply
        }
    }
    let dir=FileManager.default.temporaryDirectory.appendingPathComponent("nuphylab-model-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
    defer {try? FileManager.default.removeItem(at:dir)}
    var paths=Set<String>()
    for model in USBKeyboardModel.allCases where !model.isAir75Family && model != .kick75 {
        let board=Board(model),originalState=Board(model).state,originalColors=Board(model).colors
        let device=Air75Device(backupURL:dir.appendingPathComponent("original.json"),testModel:model,testExchange:board.exchange)
        let info=try device.connect(),caps=info["capabilities"] as? [String:Any] ?? [:]
        try check(info["modelId"] as? String == model.rawValue && device.ledCount==model.totalCount,"\(model) exact USB/LED identity")
        try check(caps["perKey"] as? Bool == true && caps["connectionWake"] as? Bool == true && caps["boardSleepLease"] as? Bool == false,"\(model) qualified lighting without AIR sleep commands")
        let map=try device.readKeymap()
        try check(map["keymapKeyCount"] as? Int == model.keymapKeyCount && map["matrixKeyCount"] as? Int == model.matrixKeyCount,"\(model) full matrix and all touchbar/encoder entries")
        try check(caps["functionKeyAdaptation"] as? Bool == (model != .air65),"\(model) physical function-row capability")
        for offset in 0..<17 {
            var changed=originalState;changed[offset] ^= 1
            try check(S4.statesMatch(originalState,changed,firmware:board.firmware,model:model) == [5,13].contains(offset),"\(model) only the proven unpopulated fields may drift")
        }
        _ = try device.armConnectionWake()
        try check(board.colors.prefix(model.keyCount*3).allSatisfy{$0==0},"\(model) wake black frame verified")
        try check(paths.insert(device.backupURL.path).inserted,"\(model) distinct recovery namespace")
        let paint=(0..<(model.canvasCount*3)).map{UInt8($0 % 251)}
        _ = try device.paint(paint,verify:true)
        try check(board.indices==Set(0..<model.keyCount) && Array(board.colors.prefix(model.keyCount*3))==Array(paint.prefix(model.keyCount*3)),"\(model) every key including indices above 83 receives exact RGB")
        try check(Array(board.colors.suffix(model.sideCount*3))==Array(originalColors.suffix(model.sideCount*3)),"\(model) per-key writes exclude side LEDs")
        board.profile=1;_ = try device.status();let beforeProfile=board.writes
        do {_ = try device.arm();throw failure("SELF_TEST","cross-profile global palette lease")}
        catch let error as BridgeError {try check(error.code=="RECOVERY_REQUIRED" && board.writes==beforeProfile,"\(model) retains global palette owner across profile switch")}
        board.profile=0;_ = try device.status();_ = try device.restore()
        try check(board.state==originalState && board.colors==originalColors && !device.recoveryPending,"\(model) exact state and palette restored")
        _ = try device.disconnect()
        var revisions = [board.firmware, board.firmware]
        revisions[0][0] -= 1
        revisions[1][0] += 1
        for (i, revision) in revisions.enumerated() {
            let unqualified=Board(model);unqualified.firmware=revision
            let reader=Air75Device(backupURL:dir.appendingPathComponent("unknown.json"),testModel:model,testExchange:unqualified.exchange)
            let status=try reader.connect()
            let features=status["capabilities"] as? [String:Any]
            try check(status["readOnly"] as? Bool == (i==0) && features?["perKey"] as? Bool == (i>0),
                      "\(model) respect protocol minimum and allow probed successors")
            do {_ = try reader.armConnectionWake();throw failure("SELF_TEST","unknown firmware armed")}
            catch let error as BridgeError {try check(error.code=="CONNECTION_WAKE_UNSUPPORTED" && unqualified.writes==0,"\(model) no unknown-firmware writes")}
            if i>0 {
                _ = try reader.arm()
                _ = try reader.paint(paint,verify:true)
                _ = try reader.restore()
                try check(unqualified.colors==originalColors && unqualified.state==originalState && !reader.recoveryPending,
                          "\(model) compatible successor paints and restores on explicit request")
            }
            _ = try reader.disconnect()
        }
    }
}

func selfTest() throws {
    var checks = 0
    func check(_ yes: Bool, _ name: String) throws {
        if !yes { throw failure("SELF_TEST", name) }
        checks += 1
    }
    let journalDir = FileManager.default.temporaryDirectory.appendingPathComponent("nuphylab-profile-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: journalDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: journalDir) }
    let journal = LightingJournals(legacyURL: journalDir.appendingPathComponent("original-lighting.json"))
    var record = LightingBackup(createdAt: "test", serial: "unit-board", firmware: [16,0,1,170,6,0,0,0],
                                state: [6,50,2,0,1,0,0,5,128,4,60,2,1,0,255,0,0], renderedColors: Array(repeating: 0, count: 312), lightingProfile: 1)
    let winData = try JSONEncoder().encode(record)
    try winData.write(to: journal.legacyURL)
    try journal.migrateLegacy(serial: "unit-board")
    try check(!journal.hasLegacy && journal.profiles == [1], "Win backup migrates without creating a Mac recovery requirement")
    try check(try Data(contentsOf: journal.url(1)) == winData, "migration preserves the original byte-for-byte")
    record.lightingProfile = nil // Pre-profile releases always addressed Mac.
    let macData = try JSONEncoder().encode(record)
    try macData.write(to: journal.legacyURL)
    try journal.migrateLegacy(serial: "unit-board")
    try check(journal.profiles == [0,1], "legacy Mac and Win journals coexist")
    try check(try Data(contentsOf: journal.url(1)) == winData, "Mac migration cannot replace the Win original")
    try check(try journal.read(journal.url(0), serial: "unit-board").lightingProfile == nil, "old profile-less backup stays readable")
    try winData.write(to: journal.legacyURL)
    do { try journal.migrateLegacy(serial: "unit-board"); throw failure("SELF_TEST", "overwrote a pending journal") }
    catch let error as BridgeError { try check(error.code == "BACKUP_MIGRATION_FAILED", "conflicting journals cannot overwrite originals") }
    try check(try Data(contentsOf: journal.legacyURL) == winData && Data(contentsOf: journal.url(1)) == winData, "both originals survive a migration conflict")
    try FileManager.default.removeItem(at: journal.legacyURL)
    try FileManager.default.removeItem(at: journal.url(0))
    try check(journal.profiles == [1], "completing one profile leaves the other profile pending")
    do { _ = try journal.read(journal.url(1), serial: "different-board"); throw failure("SELF_TEST", "accepted another device's journal") }
    catch let error as BridgeError { try check(error.code == "BACKUP_DEVICE_MISMATCH", "device identity still enforced") }
    try Data("broken".utf8).write(to: journal.legacyURL)
    do { try journal.migrateLegacy(serial: "unit-board"); throw failure("SELF_TEST", "moved corrupt recovery data") }
    catch let error as BridgeError { try check(error.code == "BACKUP_READ_FAILED" && journal.hasLegacy, "corrupt original is preserved") }
    let mapping = [["HIDKeyboardModifierMappingSrc":UInt64(0x700000069), "HIDKeyboardModifierMappingDst":UInt64(0x70000003b)]]
    var mappingWrites = 0, mappingReads = 0, mappingWaits = 0
    try KeyAdaptation.writeVerified([], read: { [] }, set: { mappingWrites += 1; return false }, settle: {})
    try check(mappingWrites == 0, "already restored mappings need no write")
    try KeyAdaptation.writeVerified([], read: { mappingReads += 1; return mappingReads < 4 ? mapping : [] },
        set: { mappingWrites += 1; return true }, settle: { mappingWaits += 1 })
    try check(mappingWrites == 1 && mappingWaits == 2, "delayed mapping restore reads again without rewriting")
    mappingWrites = 0; mappingWaits = 0
    do {
        try KeyAdaptation.writeVerified([], read: { mapping }, set: { mappingWrites += 1; return true }, settle: { mappingWaits += 1 })
        throw failure("SELF_TEST", "unverified mapping accepted")
    } catch let error as BridgeError {
        try check(error.code == "KEY_MAPPING_DENIED" && mappingWrites == 1 && mappingWaits == 5, "unverified mappings still fail after bounded readback")
    }
    try check(try permissionSettingsURL("inputMonitoring").absoluteString == "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent", "input monitoring settings destination")
    try check(try permissionSettingsURL("accessibility").absoluteString == "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility", "accessibility settings destination")
    for value: Any in ["camera", "https://example.com", 1, NSNull()] {
        do { _ = try permissionSettingsURL(value); throw failure("SELF_TEST", "arbitrary settings destination accepted") }
        catch let error as BridgeError { try check(error.code == "INVALID_PERMISSION", "unknown permission rejected") }
    }
    let bluetoothIdentity: [String:Any] = ["VendorID":2007,"ProductID":0,"Transport":"Bluetooth Low Energy","Manufacturer":"Nuphy","Product":"Air75 V3-1"]
    for name in ["Air75 V3", "Air75 V3-1", "Air75 V3-2", "Air75 V3-3"] {
        var p=bluetoothIdentity;p["Product"]=name
        try check(BluetoothKeyboard.matches(p), "Air75 V3 Bluetooth channel recognized")
    }
    for (key,value): (String,Any) in [("Product","Air75 V2-1"),("Product","ATK Ghost ULTIMATE"),("Product","Air75 V3-4"),("VendorID",0x19f5),("ProductID",1),("Manufacturer","Other"),("Transport","USB")] {
        var p=bluetoothIdentity;p[key]=value
        try check(!BluetoothKeyboard.matches(p), "unverified Bluetooth identity rejected")
    }
    for i:UInt64 in 0..<12 {
        let row=["HIDKeyboardModifierMappingSrc":0x700000068+i,"HIDKeyboardModifierMappingDst":0x70000003a+i]
        try check(KeyAdaptation.validMappings([row],bluetooth:true),"extended function key maps to corresponding standard key")
        try check(KeyAdaptation.validMappings([row],bluetooth:false),"USB extended function key maps to corresponding standard key")
        try check(!KeyAdaptation.validMappings([row,row],bluetooth:true),"duplicate mapping rejected")
        try check(!KeyAdaptation.validMappings([row,row],bluetooth:false),"USB duplicate mapping rejected")
        let keycap=["HIDKeyboardModifierMappingSrc":0x700000068+i,"HIDKeyboardModifierMappingDst":KeyAdaptation.keycapUsages[Int(i)]]
        for wireless in [false,true] {
            try check(KeyAdaptation.validMappings([keycap],bluetooth:wireless,keycaps:true),"keycap function follows exact physical F position")
            let shifted=["HIDKeyboardModifierMappingSrc":0x700000068+i,"HIDKeyboardModifierMappingDst":KeyAdaptation.keycapUsages[(Int(i)+1)%12]]
            try check(!KeyAdaptation.validMappings([shifted],bluetooth:wireless,keycaps:true),"shifted keycap order rejected")
        }
    }
    for (source,target):(UInt64,UInt64) in [(0x700000004,0x70000003a),(0xc000000e9,0x700000045),(0x700000068,0x70000003b),(0x700000074,0x700000046)] {
        try check(!KeyAdaptation.validMappings([["HIDKeyboardModifierMappingSrc":source,"HIDKeyboardModifierMappingDst":target]],bluetooth:true),"Bluetooth mapping cannot change typing, media or unrelated keys")
    }
    let frame = try S4.frame(command: 0xd5, length: 17, key: 0x5a)
    try check(frame.count == 64 && frame[0] == 0x55 && frame[3] == S4.checksum(frame), "request checksum")
    try check(frame[4] == 17 ^ 0x5a && frame[7] == 0x5a && frame[8] == 0, "route XOR and zero padding")
    let lightsOff: [UInt8] = [0,0,3,0,0,0,0,0,0,2,0,0,0,0,255,255,255]
    var lightsOn = lightsOff; lightsOn[0] = 21; lightsOn[1] = 100; lightsOn[4] = 1
    try check(S4.stateMismatchCode(expected: lightsOn, observed: lightsOff) == "LIGHTING_DISABLED", "disabled master switch mismatch")
    try check(S4.stateMismatchCode(expected: lightsOn, observed: lightsOn) == "STATE_VERIFY_FAILED", "ordinary mismatch keeps general error")
    try check(S4.stateMismatchCode(expected: lightsOff, observed: lightsOff) == "STATE_VERIFY_FAILED", "restoring off does not demand hardware wake")
    try check(S4.stateMismatchCode(expected: lightsOn, observed: []) == "STATE_VERIFY_FAILED", "truncated state cannot be classified as off")
    let offTarget = S4.restoreTarget(lightsOff)
    try check(offTarget[0] == 2 && Array(offTarget.dropFirst()) == Array(lightsOff.dropFirst()), "unwritable mode zero restores a stock dark state")
    try check(S4.restoreTarget(lightsOn) == lightsOn, "normal state restores exactly")
    var sideOn = lightsOff; sideOn[10] = 60
    try check(S4.restoreTarget(sideOn) == sideOn, "side lighting is not mistaken for a master-off state")
    let state: [UInt8] = [2,75,2,0,0,0,0,190,174,4,60,2,1,0,255,0,0]
    let verifiedFirmware: [UInt8] = [16,0,1,170,6,0,0,0]
    var reservedDrift = state; reservedDrift[5] = 81; reservedDrift[13] = 198
    try check(S4.statesMatch(state, reservedDrift, firmware: verifiedFirmware), "unimplemented palette fields cannot fail restoration")
    try check(!S4.statesMatch(state, reservedDrift, firmware: [17,0,1,170,6,0,0,0]), "other firmware keeps exact comparison")
    try check(!S4.statesMatch(state, [], firmware: verifiedFirmware), "truncated readback fails")
    let latestFirmware: [UInt8] = [23,0,1,170,6,0,0,0]
    try check(S4.mainColorReadback([64,0,14]) == [64,0,17], "captured firmware HSV round-trip drift")
    try check(S4.mainColorReadback(try S4.exactMainColorInput([64,0,14])) == [64,0,14], "captured original colour restores exactly")
    for r in stride(from:0,through:255,by:17) {
        for g in stride(from:0,through:255,by:17) {
            for b in stride(from:0,through:255,by:17) {
                let observed = S4.mainColorReadback([UInt8(r),UInt8(g),UInt8(b)])
                try check(S4.mainColorReadback(try S4.exactMainColorInput(observed)) == observed, "quantized colour has an exact restore input")
            }
        }
    }
    let futureFirmware: [UInt8] = [99,0,1,170,6,0,0,0]
    let shapeState: [UInt8] = [22,75,2,0,0,3,0,190,174,4,60,2,1,0,255,0,0,3,24,48,96,2]
    try check(S4.stateLength(verifiedFirmware) == 17 && S4.stateLength(latestFirmware) == 22, "official old and extended state schemas")
    try check(S4.stateLength([17,0,1,170,6,0,0,0]) == 22, "shape schema begins at official 1.0.17.6 boundary")
    try check(S4.stateLength(futureFirmware) == 22 && S4.supportsPerKey(futureFirmware), "compatible future minor releases are not version-locked")
    try check(!S4.supportsPerKey([15,0,1,170,6,0,0,0]), "pre-custom firmware remains read-only")
    for invalid: [UInt8] in [[], [23,0,2,170,6,0,0,0], [23,0,1,0,6,0,0,0], [23,0,1,170,7,0,0,0]] {
        try check(S4.stateLength(invalid) == nil && !S4.supportsPerKey(invalid), "unknown protocol families fail closed")
    }
    try check(S4.validState(shapeState, firmware: latestFirmware), "complete preset configuration accepted")
    try check(!S4.validState(state, firmware: latestFirmware), "new firmware cannot silently use a truncated legacy backup")
    try check(!S4.validState(shapeState, firmware: verifiedFirmware), "extended state cannot be sent to old firmware")
    for (offset,value): (Int,UInt8) in [(0,23),(1,101),(2,5),(3,4),(4,2),(9,5),(10,101),(11,5),(12,2),(17,8),(21,5)] {
        var invalid = shapeState; invalid[offset] = value
        try check(!S4.validState(invalid, firmware: latestFirmware), "out-of-schema field rejected: \(offset)")
        try check(S4.readableState(invalid, firmware: latestFirmware) == (offset == 21), "read tolerance is restricted to preset speed")
    }
    for speed in 0...255 {
        var rawState = shapeState; rawState[21] = UInt8(speed)
        var target = rawState; target[0] = 21; target[1] = 100
        try check(S4.readableState(rawState, firmware: latestFirmware), "readback preset speed retained without normalization")
        let plan = try S4.stateWritePlan(target, current: rawState, firmware: latestFirmware)
        try check(plan.count == 1 && plan[0].address == 0 && plan[0].payload == Array(target.prefix(17)), "untouched preset never enters D6 payload")
    }
    var rawPreset = shapeState; rawPreset[21] = 94
    let driftPlan = try S4.stateWritePlan(rawPreset, current: shapeState, firmware: latestFirmware)
    try check(driftPlan.count == 1 && driftPlan[0].address == 0 && driftPlan[0].payload == Array(rawPreset.prefix(17)),
              "stale preset fields can never enter any D6 write")
    let validPlan = try S4.stateWritePlan(shapeState, current: rawPreset, firmware: latestFirmware)
    try check(validPlan.count == 1 && validPlan[0].payload.count == 17, "valid presets also remain outside software ownership")
    let legacyPlan = try S4.stateWritePlan(state, current: state, firmware: verifiedFirmware)
    try check(legacyPlan.count == 1 && legacyPlan[0].address == 0 && legacyPlan[0].payload == state, "legacy full-state writes unchanged")
    var differentShape = rawPreset; differentShape[17] = 4
    let partialPlan = try S4.stateWritePlan(rawPreset, current: differentShape, firmware: latestFirmware)
    try check(partialPlan.count == 1 && partialPlan[0].payload.count == 17, "changed shape is preserved instead of replayed")
    let futurePlan = try S4.stateWritePlan(rawPreset, current: differentShape, firmware: futureFirmware)
    try check(futurePlan.count == 1 && futurePlan[0].payload.count == 17, "extended schemas never get inferred preset setters")
    for offset in shapeState.indices {
        var changed = shapeState; changed[offset] ^= 1
        let ignored = offset == 5 || offset == 13 || offset >= 17
        try check(S4.ownedStateMatches(shapeState, changed, firmware: latestFirmware) == ignored,
                  "owned verification remains strict outside preset aliases and reserved slots: \(offset)")
    }
    try check(!S4.ownedStateMatches(shapeState, [], firmware: latestFirmware), "owned verification rejects truncated responses")
    var changedRaw = rawPreset; changedRaw[21] = 95
    try check(!S4.statesMatch(rawPreset, changedRaw, firmware: latestFirmware), "read tolerance never skips restoration equality")
    for offset in shapeState.indices {
        var changed = shapeState; changed[offset] ^= 1
        try check(S4.statesMatch(shapeState, changed, firmware: latestFirmware) == (offset == 13), "latest schema verifies every implemented byte: \(offset)")
        try check(!S4.statesMatch(shapeState, changed, firmware: futureFirmware), "future releases get no inferred reserved-byte exceptions: \(offset)")
    }
    let geometry: [UInt8] = [0,8,4,6,16,2,0,0]
    try check(S4.validGeometry(geometry), "ANSI S4 geometry accepted")
    for offset in 0...4 {
        var invalid = geometry; invalid[offset] = 99
        try check(!S4.validGeometry(invalid), "changed model or matrix rejected")
    }
    for profile: UInt8 in [0,1] {
        var reply = try S4.frame(command: 0xd5, length: 22, payload: shapeState, handle: profile, key: 0x80)
        reply[0] = 0xaa
        try check(try S4.decode(reply, command: 0xd5, length: 22, handle: profile, key: 0x80) == shapeState, "22-byte state including all shape fields roundtrips")
        do { _ = try S4.decode(reply, command: 0xd5, length: 17, handle: profile, key: 0x80); throw failure("SELF_TEST", "truncated schema route accepted") }
        catch let error as BridgeError { try check(error.code == "ROUTE_MISMATCH", "wrong state length rejected") }
        let frame = try S4.frame(command: 0xd8, length: 4, payload: [0,8,16,24], handle: profile, key: 0x80)
        try check(frame[7] == profile ^ 0x80, "custom colors use the active profile")
    }
    var extendedOff = lightsOff + [3,24,48,96,2]
    let restoredOff = S4.restoreTarget(extendedOff)
    try check(restoredOff[0] == 2 && Array(restoredOff.suffix(5)) == Array(extendedOff.suffix(5)), "off restoration retains preset fields")
    extendedOff[0] = 21; extendedOff[1] = 100
    try check(S4.stateMismatchCode(expected: extendedOff, observed: lightsOff + [3,24,48,96,2]) == "LIGHTING_DISABLED", "new schema still recognizes physical master off")
    var extendedBackup = record
    extendedBackup.firmware = latestFirmware; extendedBackup.state = shapeState; extendedBackup.lightingProfile = 0
    let extendedData = try JSONEncoder().encode(extendedBackup)
    try extendedData.write(to: journal.url(0))
    try check(try journal.read(journal.url(0), serial: "unit-board").state == shapeState, "extended journal keeps shape configuration")
    let preserved = try journal.preservePresetHistory(extendedBackup, serial: "unit-board")
    try check((try Data(contentsOf: preserved)) == extendedData && (try Data(contentsOf: journal.url(0))) == extendedData,
              "preset history copies exact bytes without moving or rewriting the active backup")
    let preservedAgain = try journal.preservePresetHistory(extendedBackup, serial: "unit-board")
    try check(preservedAgain.path == preserved.path &&
              (try FileManager.default.contentsOfDirectory(atPath: preserved.deletingLastPathComponent().path)).count == 1,
              "repeated recovery reuses identical durable history")
    let archived = try journal.archiveBeforeFirmwareChange(extendedBackup, serial: "unit-board")
    try check(try Data(contentsOf: archived) == extendedData, "firmware upgrade history preserves original bytes")
    try check(!FileManager.default.fileExists(atPath: journal.url(0).path) && journal.profiles == [1], "archiving one firmware baseline leaves the other profile intact")
    try extendedData.write(to: journal.url(0))
    let secondArchive = try journal.archiveBeforeFirmwareChange(extendedBackup, serial: "unit-board")
    try check(archived != secondArchive && FileManager.default.fileExists(atPath: archived.path), "repeat upgrades cannot overwrite recovery history")
    try extendedData.write(to: journal.url(0))
    let custom = (0..<252).map { UInt8($0 % 251) }
    let paletteBackup = try journal.saveCustomColors(custom, record: extendedBackup, serial: "unit-board")
    let persistedPalette = try journal.read(journal.url(0), serial: "unit-board")
    try check(persistedPalette.customColors == custom && persistedPalette.state == shapeState, "custom palette is durable before D8 and original state is retained")
    try check(persistedPalette.renderedColors == extendedBackup.renderedColors, "capturing a hidden palette cannot replace the original rendered frame")
    do { _ = try journal.saveCustomColors([1,2,3], record: paletteBackup, serial: "unit-board"); throw failure("SELF_TEST", "short palette was persisted") }
    catch let error as BridgeError { try check(error.code == "INVALID_BACKUP", "short palette rejected before journal mutation") }
    try check(try journal.read(journal.url(0), serial: "unit-board").customColors == custom, "failed palette update retains recovery original")
    for index in state.indices where index != 5 && index != 13 {
        var mismatch = reservedDrift; mismatch[index] ^= 1
        try check(!S4.statesMatch(state, mismatch, firmware: verifiedFirmware), "every implemented setting remains strict: \(index)")
    }
    for profile: UInt8 in [0,1] {
        for plaintext in [true,false] {
            var reply = try S4.frame(command: 0xd5, length: 17, payload: state, handle: profile, key: 0x5a)
            try check(reply[7] == profile ^ 0x5a, "lighting route follows selected Mac/Win profile")
            reply[0] = 0xaa
            if plaintext { reply.replaceSubrange(4..<8, with: [17,0,0,profile]); reply[3] = S4.checksum(reply) }
            try check(try S4.decode(reply, command: 0xd5, length: 17, handle: profile, key: 0x5a) == state, "both profile routes decode")
            do { _ = try S4.decode(reply, command: 0xd5, length: 17, handle: 1-profile, key: 0x5a); throw failure("SELF_TEST", "wrong profile accepted") }
            catch let error as BridgeError { try check(error.code == "ROUTE_MISMATCH", "wrong profile remains rejected") }
        }
    }
    let oldBackup = LightingBackup(createdAt: "test", serial: "", firmware: [16,0,1,170,6,0,0,0], state: state, renderedColors: Array(repeating: 0, count: 312))
    let decodedOld = try JSONDecoder().decode(LightingBackup.self, from: JSONEncoder().encode(oldBackup))
    try check((decodedOld.lightingProfile ?? 0) == 0, "legacy backup belongs to old fixed Mac route")
    var winBackup = oldBackup; winBackup.lightingProfile = 1
    try check(try JSONDecoder().decode(LightingBackup.self, from: JSONEncoder().encode(winBackup)).lightingProfile == 1, "Win profile survives backup persistence")
    for plaintext in [true, false] {
        var reply = try S4.frame(command: 0xd5, length: 17, payload: state, key: 0x5a)
        reply[0] = 0xaa
        if plaintext { reply.replaceSubrange(4..<8, with: [17,0,0,0]); reply[3] = S4.checksum(reply) }
        try check(try S4.decode(reply, command: 0xd5, length: 17, key: 0x5a) == state, "both reply routing forms")
        reply[10] ^= 1
        do { _ = try S4.decode(reply, command: 0xd5, length: 17, key: 0x5a); throw failure("SELF_TEST", "corruption accepted") }
        catch let error as BridgeError { try check(error.code == "INVALID_CHECKSUM", "corruption rejected") }
    }
    var identity = try S4.frame(command: 0xa1, length: 8, payload: [0x10,0,1,0xaa,6,0,0,0], key: 0x37)
    identity[0] = 0xaa
    let (key, info) = try S4.identify(identity)
    try check(key == 0x37 && info[0] == 0x10, "A1 key derivation without EE")
    try check(S4.firmwareVersion(info) == "1.0.16.6", "current version from S4 fields")
    try check(S4.firmwareVersion([14,0,1,170,6,0,0,0]) == "1.0.14.6", "older version is readable")
    try check(S4.firmwareVersion([10,0,0,170,6,0,0,0]) == "0.0.10.6", "legacy zero-major version")
    try check(S4.firmwareVersion([17,2,1,170,1,2,88,99]) == "1.2.17.513", "16-bit fourth component and reserved tail")
    try check(S4.firmwareVersion([16,0,1,0,6,0,0,0]) == "unknown", "invalid version marker")
    try check(S4.firmwareVersion([16,0,1,170,6]) == "unknown", "truncated version rejected")
    var legacyIdentity = try S4.frame(command: 0xa1, length: 8, payload: [10,0,0,170,6,0,0,0], key: 0x80)
    legacyIdentity[0] = 0xaa
    let (_, legacyInfo) = try S4.identify(legacyIdentity)
    try check(S4.firmwareVersion(legacyInfo) == "0.0.10.6", "identify legacy firmware read-only")
    // Captured from this Air75 V3 with the existing session key 0x80.
    // D1 encrypts only E8 (68 XOR 80); all bytes after it remain zero.
    let capturedCount: [UInt8] = [0xaa,0xd1,0,0xe9,0x81,0x80,0x80,0x80,0xe8] + [UInt8](repeating: 0, count: 55)
    try check(try S4.decodeLEDCount(capturedCount, key: 0x80) == 104, "captured nonzero-key LED count")
    for sessionKey in UInt8.min...UInt8.max {
        for encryptedRoute in [false, true] {
            // Wire fixture, constructed independently from the request encoder.
            var reply: [UInt8] = [0xaa,0xd1,0,0,1,0,0,0,104 ^ sessionKey] + [UInt8](repeating: 0, count: 55)
            if encryptedRoute { for i in 4..<8 { reply[i] ^= sessionKey } }
            reply[3] = UInt8(reply.dropFirst(4).reduce(0) { $0 + Int($1) } & 255)
            try check(try S4.decodeLEDCount(reply, key: sessionKey) == 104, "one-byte D1 across every key and route")
        }
    }
    for wrongCount: UInt8 in [0,83,103,105,255] {
        var reply = capturedCount
        reply[8] = wrongCount ^ 0x80; reply[3] = S4.checksum(reply)
        do { _ = try S4.decodeLEDCount(reply, key: 0x80); throw failure("SELF_TEST", "wrong LED count accepted") }
        catch let error as BridgeError { try check(error.code == "WRONG_LED_COUNT", "unexpected LED count remains rejected") }
    }
    var staleCount = capturedCount
    staleCount[4] = 2 ^ 0x80; staleCount[3] = S4.checksum(staleCount)
    let legacyPayload = try S4.decode(staleCount, command: 0xd1, length: 2, key: 0x80)
    try check(Int(legacyPayload[0]) + 256 * Int(legacyPayload[1]) == 32872, "reproduce old padding-as-count bug")
    do { _ = try S4.decodeLEDCount(staleCount, key: 0x80); throw failure("SELF_TEST", "stale two-byte D1 route accepted") }
    catch let error as BridgeError { try check(error.code == "ROUTE_MISMATCH", "stale D1 response remains rejected") }
    var corruptCount = capturedCount; corruptCount[8] ^= 1
    do { _ = try S4.decodeLEDCount(corruptCount, key: 0x80); throw failure("SELF_TEST", "corrupt D1 accepted") }
    catch let error as BridgeError { try check(error.code == "INVALID_CHECKSUM", "D1 checksum remains enforced") }
    try check(try parseColors([String](repeating: "#ff4080", count: 84), count: 84).count == 252, "84-key input")
    try check(hexColors([255,64,128]) == ["#ff4080"], "RGB formatting")
    do { _ = try S4.frame(command: 0xef, length: 0, key: 0); throw failure("SELF_TEST", "IAP accepted") }
    catch let error as BridgeError { try check(error.code == "INVALID_FRAME", "IAP forbidden") }
    do { _ = try parseColors(["#ffffff"], count: 84); throw failure("SELF_TEST", "short frame accepted") }
    catch let error as BridgeError { try check(error.code == "INVALID_COLORS", "short frame rejected") }
    try check(try TriggerHooks.requestedCode(["enabled": true, "keyCode": 49]) == 49, "space lighting trigger")
    try check(try TriggerHooks.requestedCode(["enabled": false]) == nil, "lighting trigger disabled without key")
    try check(try TriggerHooks.requestedCode(["enabled": true, "keyCode": 0]) == 0, "zero key code remains valid")
    let invalidTriggerCommands: [[String: Any]] = [
        ["enabled": 1, "keyCode": 49], ["enabled": true, "keyCode": true],
        ["enabled": true, "keyCode": 49.5], ["enabled": true, "keyCode": -1],
        ["enabled": true, "keyCode": 55], ["enabled": true, "keyCode": 63],
        ["enabled": true, "keyCode": 49, "suppress": true],
        ["enabled": true, "keyCode": 49, "modifiers": ["command"]]
    ]
    for command in invalidTriggerCommands {
        do {
            _ = try TriggerHooks.requestedCode(command)
            throw failure("SELF_TEST", "invalid lighting trigger configuration accepted")
        } catch let error as BridgeError {
            try check(["INVALID_TRIGGER_KEY", "INVALID_TRIGGER_MONITOR"].contains(error.code), "invalid lighting trigger configuration rejected")
        }
    }
    try check(TriggerHooks.shouldTrigger(type: .keyDown, code: 49, flags: [], autorepeat: 0, configuredCode: 49), "selected trigger key matches")
    try check(!TriggerHooks.shouldTrigger(type: .keyDown, code: 0, flags: [], autorepeat: 0, configuredCode: 49), "unrelated typing ignored")
    try check(!TriggerHooks.shouldTrigger(type: .keyDown, code: 49, flags: [], autorepeat: 1, configuredCode: 49), "held trigger does not repeat")
    try check(!TriggerHooks.shouldTrigger(type: .keyUp, code: 49, flags: [], autorepeat: 0, configuredCode: 49), "trigger release ignored")
    try check(!TriggerHooks.shouldTrigger(type: .keyDown, code: 49, flags: [], autorepeat: 0, configuredCode: nil), "disabled trigger ignores keys")
    for flag: CGEventFlags in [.maskCommand, .maskAlternate, .maskControl, .maskShift] {
        try check(!TriggerHooks.shouldTrigger(type: .keyDown, code: 49, flags: flag, autorepeat: 0, configuredCode: 49), "modified trigger ignored")
    }
    let typingCodes = try TriggerHooks.requestedTypingCodes(["enabled":true,"mode":"typing","keyCodes":[0,49,56,60,57,105]])
    try check(typingCodes == Set([0,49,56,60,57,105]), "typing observer validates explicit positions")
    var factoryMac = Array(repeating: 0, count: 98), factoryWin = factoryMac
    factoryWin[4] = 61; factoryMac[4] = 0x7e07
    let searchMap: [String:Any] = ["readOnly":true, "geometryVerified":true, "locationId":9, "productId":0x1028,
                                     "mode":0, "firmwareVersion":"2.0.0.7", "defaults":[factoryMac,factoryWin], "active":factoryMac]
    try check(LightingFunctionRow.ExtendedRow(searchMap)?.factorySearch == true, "reviewed Air75 factory search is eligible on Mac")
    for product in [0x1028,0x1029,0x102a] {
        for version in ["2.0.2.8","2.1.1.9"] {
            var map=searchMap
            map["productId"]=product; map["firmwareVersion"]=version
            try check(LightingFunctionRow.ExtendedRow(map)?.factorySearch == true, "factory F4 follows the AIRLINK family on all Air75 layouts")
        }
    }
    var standardSearch = factoryMac; standardSearch[4] = 61
    var ambiguous = factoryMac; ambiguous[8] = 0x7e07
    for change: [String:Any] in [["mode":1], ["firmwareVersion":"1.0.23.6"], ["firmwareVersion":"2..2.8"], ["firmwareVersion":"3.0.0.8"], ["productId":0x1026], ["readOnly":false],
        ["geometryVerified":false], ["locationId":0], ["active":standardSearch], ["active":ambiguous], ["defaults":[standardSearch,factoryWin]]] {
        try check(LightingFunctionRow.ExtendedRow(searchMap.merging(change){_,new in new})?.factorySearch != true,
                  "custom, ambiguous, old or unverified F4 maps cannot interpret a search chord")
    }
    for (first, second, gap, allowed): (UInt32, UInt32, UInt64, Bool) in [
        (0x2c,0xe3,0,true),(0xe3,0x2c,0,true),(0xe3,0x2c,1,false),
        (0xe3,0x2c,1_000_000,false),(0xe3,0x2c,4_000_000,false),(0x2c,0xe3,8_000_000,false),
        (0xe3,0x2c,164_000_000,false),(0xe7,0x2c,0,false),(0x2c,0x2c,0,false)] {
        var observed = LightingFactorySearch()
        let start = UInt64(10_000_000_000)
        try check(observed.observe(usage:first,down:true,ticks:start) == nil, "isolated key never creates a search alias")
        try check((observed.observe(usage:second,down:true,ticks:start+gap) != nil) == allowed,
                  "measured factory and manual traces, one-tick differences and repeated reports stay distinct")
        try check(observed.observe(usage:second,down:true,ticks:start+gap) == nil, "held element never duplicates F4")
    }
    var search = LightingFactorySearch()
    // Measured on the attached Air75 V3: factory Space down first, left Command on the very
    // same report; both released together 50.03ms later. A second press works.
    for t:UInt64 in [1_000_000_000,1_300_000_000] {
        _ = search.observe(usage:0x2c,down:true,ticks:t)
        try check(search.observe(usage:0xe3,down:true,ticks:t) == t, "each factory press emits once at its hardware timestamp")
        _ = search.observe(usage:0x2c,down:false,ticks:t+50_030_000)
        try check(search.observe(usage:0xe3,down:false,ticks:t+50_030_000) == nil, "both same-frame releases are silent")
    }
    for physicalFirst in [true,false] {
        let gate = LightingRowPresses(tolerance:0.004)
        var bottom = [Int]()
        let press = LightingFactorySearch.Press(command:10,space:10)
        if physicalFirst { try check(gate.replaceFactoryAliases(press), "physical-first search accepted") }
        gate.session(code:55,time:10.0002,waitForHID:true) { bottom.append(55) }
        gate.session(code:49,time:10.0022,waitForHID:true) { bottom.append(49) }
        if !physicalFirst { try check(gate.replaceFactoryAliases(press), "session-first search accepted") }
        gate.session(code:55,time:10.06,waitForHID:true) { bottom.append(55) }
        gate.session(code:49,time:10.14,waitForHID:true) { bottom.append(49) }
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        while bottom.count < 2 && ProcessInfo.processInfo.systemUptime < deadline { pump(0.01) }
        try check(bottom == [55,49], "cancel only the matched bottom-row waves; keep ordinary later Command and Space")
        try check(!gate.replaceFactoryAliases(.init(command:10.06, space:10.14)), "late HID cannot add F4 after fallback was displayed")
    }
    let rowKeys = LightingFunctionRow.keyCodes
    let mediaRow = KeyAdaptation.keycapUsages
    for index in rowKeys.indices {
        try check(TriggerHooks.shouldTriggerTyping(type:.keyDown,code:rowKeys[index],flags:.maskSecondaryFn,autorepeat:0,
                  configured:Set(rowKeys)), "F-row VK accepts system Fn mode at every position")
        try check(LightingFunctionRow.position(page:7,usage:UInt32(58+index)) == index,
                  "raw F key maps to its physical position even when consumed globally")
        try check(LightingFunctionRow.position(page:UInt32(mediaRow[index] >> 32),usage:UInt32(truncatingIfNeeded:mediaRow[index])) == index,
                  "consumer/system usage maps to the same physical F key")
        let gate = LightingRowPresses()
        var fired = 0
        if gate.physical(code:rowKeys[index],alias:nil,time:1) { fired += 1 }
        gate.session(code:rowKeys[index],time:1.001) { fired += 1 }
        gate.session(code:rowKeys[index],time:1.013) { fired += 1 }
        if gate.physical(code:rowKeys[index],alias:nil,time:1.012) { fired += 1 }
        try check(fired == 2, "raw/CG duplicate matching supports either arrival order and adjacent real taps")
    }
    try check(!LightingFunctionRow.supportsMedia(vendor:0x1234,builtIn:false,keyboard:true),
              "a mouse that advertises a keyboard collection cannot masquerade as media-row keys")
    try check(LightingFunctionRow.supportsMedia(vendor:0,builtIn:true,keyboard:true), "built-in Mac keyboard can supply media-row input")
    let defaults = Array(58...69)
    let extendedValues = Array(104...115)
    func rowMap(_ active: [Int]) -> LightingFunctionRow.ExtendedRow? {
        LightingFunctionRow.ExtendedRow(["readOnly":true,"geometryVerified":true,"locationId":11,"productId":0x1028,
                                         "defaults":[active,defaults + Array(repeating:0,count:active.count-12)],"active":active])
    }
    let extended = rowMap(extendedValues)
    var isoWindows = [Int](repeating:0, count:98)
    isoWindows[16] = 0x35
    isoWindows[65] = 0x64
    var isoMac = isoWindows
    isoMac.swapAt(16,65)
    func isoCodes(_ active: [Int], product: Int = 0x102a, geometry: Bool = true) -> [UInt32:Int]? {
        LightingFunctionRow.ExtendedRow(["readOnly":true,"geometryVerified":geometry,"locationId":11,
            "productId":product, "defaults":[isoMac,isoWindows],"active":active])?.isoLightCodes
    }
    try check(isoCodes(isoMac) == [0x35:0x0a,0x64:0x32], "physical ISO Mac Shift-Z extra and below-Esc positions")
    try check(isoCodes(isoWindows) == [0x35:0x32,0x64:0x0a], "physical ISO Windows layer keeps both positions")
    var duplicated = isoMac
    duplicated[33] = 0x35
    var remapped = isoMac
    remapped[16] = 0x2c
    try check(isoCodes(duplicated)?.isEmpty == true && isoCodes(remapped)?.isEmpty == true,
              "non-unique or remapped ISO positions use ordinary session behavior")
    try check(isoCodes(isoMac,product:0x1028)?.isEmpty == true && isoCodes(isoMac,product:0x1029)?.isEmpty == true &&
              isoCodes(isoMac,geometry:false) == nil,"ANSI, JIS and unverified devices never enable ISO pairing")
    let uptimeNow = ProcessInfo.processInfo.systemUptime
    try check(abs(LightingFunctionRow.sessionUptime(mach_absolute_time(),now:uptimeNow) - uptimeNow) < 0.1 &&
              abs(LightingFunctionRow.sessionUptime(DispatchTime.now().uptimeNanoseconds,now:uptimeNow) - uptimeNow) < 0.1,
              "both hardware clock domains pair with the ISO HID report")
    func calculatorMap(_ product:Int, _ active:[Int]) -> LightingFunctionRow.ExtendedRow? {
        let layout = defaults + [178,0]
        return LightingFunctionRow.ExtendedRow(["readOnly":true,"geometryVerified":true,"locationId":11,"productId":product,
                                                "defaults":[layout,layout],"active":active])
    }
    // ISO and JIS share a matrix geometry, but only JIS has these input keys.
    var jisDefault = [Int](repeating:0, count:98)
    jisDefault[83] = 0x8b; jisDefault[88] = 0x8a; jisDefault[89] = 0x88
    for code in LightingFunctionRow.jisPositions.keys {
        let usage = code & 0xffff
        func position(_ product: Int, _ active: [Int]) -> Int? {
            let keyMap: [String:Any] = ["readOnly":true,"geometryVerified":true,"locationId":11,"productId":product,
                                       "defaults":[jisDefault,jisDefault],"active":active]
            return LightingFunctionRow.lightCode(page:7,usage:UInt32(usage),calibrated:LightingFunctionRow.ExtendedRow(keyMap))
        }
        try check(position(0x1029,jisDefault) == code && position(0x102a,jisDefault) == nil,
                  "JIS input-method position is scoped to the calibrated JIS device")
        var duplicate = jisDefault; duplicate[0] = usage
        var moved = jisDefault; moved.swapAt(0,jisDefault.firstIndex(of:usage)!)
        try check(position(0x1029,duplicate) == nil && position(0x1029,moved) == nil,
                  "remapped or duplicated input-method events do not light the old JIS position")
    }
    let calcPosition = LightingFunctionRow.calculatorPosition
    for board in [0x1036,0x1037] {
        try check(LightingFunctionRow.lightCode(page:12,usage:0x192,calibrated:calculatorMap(board,defaults+[178,0])) == calcPosition,
                  "dedicated NODE100 calculator has a HID-derived light position")
        for invalid in [defaults+[178,178], defaults+[0,178], defaults+[0,0]] {
            try check(LightingFunctionRow.lightCode(page:12,usage:0x192,calibrated:calculatorMap(board,invalid)) == nil,
                      "shared, moved or remapped calculator cannot masquerade as the known physical key")
        }
    }
    try check(LightingFunctionRow.lightCode(page:12,usage:0x192,calibrated:calculatorMap(0x1028,defaults+[178,0])) == nil
              && LightingFunctionRow.lightCode(page:12,usage:0x192,calibrated:nil) == nil,"unsupported or uncalibrated board has no calculator light alias")
    try check(!TriggerHooks.allowedCodes.contains(calcPosition) && TriggerHooks.allowedTypingCodes.contains(calcPosition)
              && !TriggerHooks.shouldTriggerTyping(type:.keyDown,code:calcPosition,flags:[],autorepeat:0,configured:[calcPosition]),
              "calculator is an opt-in HID position and cannot be supplied as a CG key or single-key shortcut")
    let factoryRow = [105,106,32262,32263,32264,32278,172,174,171,168,170,169]
    try check(rowMap(factoryRow)?.indices == [105:0,106:1], "factory F1/F2 calibration distinguishes extended VK aliases")
    try check(rowMap(factoryRow + [105])?.indices[105] == nil, "ambiguous extended report keeps its original identity")
    let sharedRow = rowMap(factoryRow + [168,169])
    try check(sharedRow?.mediaPosition(9) == 9 && sharedRow?.sharedMediaPositions == Set([9,11]),
              "F10/mute and F12/volume shared with a knob still identify one illuminated row position")
    let sharedCode = rowKeys[9]
    try check(TriggerHooks.acceptsPhysicalRow(code:sharedCode,shared:true,flags:[],typing:[sharedCode],single:nil)
              && !TriggerHooks.acceptsPhysicalRow(code:sharedCode,shared:true,flags:[],typing:[],single:sharedCode)
              && TriggerHooks.acceptsPhysicalRow(code:sharedCode,shared:false,flags:[],typing:[],single:sharedCode),
              "a shared report lights in any-key mode, but only a dedicated F key fires a single binding")
    var duplicateF = factoryRow
    duplicateF[8] = duplicateF[9]
    try check(rowMap(duplicateF)?.mediaPosition(9) == nil, "two F positions sharing the same report have no unambiguous light origin")
    let sharedGate = LightingRowPresses()
    var sharedSingleCount = 0
    sharedGate.session(code:sharedCode,time:1,waitForHID:true) { sharedSingleCount += 1 }
    if sharedGate.physical(code:sharedCode,alias:nil,time:1.001),
       TriggerHooks.acceptsPhysicalRow(code:sharedCode,shared:true,flags:[],typing:[],single:sharedCode) { sharedSingleCount += 1 }
    pump(0.05)
    try check(sharedSingleCount == 0, "a delayed shared media report suppresses even a translated F10 delivered first")
    try check(rowMap(factoryRow)?.mediaPosition(11) == 11, "dedicated volume-up usage maps to F12")
    for index in 0..<12 {
        try check(LightingFunctionRow.position(page:7,usage:UInt32(104+index),extended:extended?.indices ?? [:]) == index,
                  "verified extended row uses its current F position")
        try check(LightingFunctionRow.position(page:7,usage:UInt32(104+index)) == nil,
                  "uncalibrated F13-F24 never masquerade as physical F1-F12")
    }
    try check(LightingFunctionRow.position(page:7,usage:0x2c) == nil, "ordinary Space and Spotlight macros have no distinct F4 report")
    try check(LightingFunctionRow.position(page:7,usage:4) == nil, "F-row observer never interprets ordinary letters")
    let aliases = LightingRowPresses()
    var aliasesEmitted = [Int]()
    aliases.session(code:107,time:1) { aliasesEmitted.append(107) }
    if aliases.physical(code:122,alias:107,time:1.001) { aliasesEmitted.append(122) }
    aliases.session(code:113,time:2) { aliasesEmitted.append(113) }
    pump(0.05)
    try check(aliasesEmitted == [122,113], "calibrated F14 beats its Scroll alias; true Pause passes")
    aliases.session(code:105,time:3) { aliasesEmitted.append(105) }
    aliases.clear(); pump(0.05)
    try check(aliasesEmitted == [122,113], "disarm cancels deferred alias events")
    try check(try TriggerHooks.requestedTypingCodes(["enabled":true,"mode":"typing","keyCodes":[107,113]]) == Set([107,113]),
              "full-size boards may request ScrollLock and Pause")
    let keypadTypingCodes = try TriggerHooks.requestedTypingCodes(["enabled":true,"mode":"typing","keyCodes":[0x47,0x4C,0x53,0x5C]])
    try check(TriggerHooks.shouldTriggerTyping(type:.keyDown,code:0x53,flags:[],autorepeat:0,configured:keypadTypingCodes), "typing observer accepts requested ANSI keypad positions")
    try check(!TriggerHooks.shouldTriggerTyping(type:.keyDown,code:0x53,flags:[],autorepeat:1,configured:keypadTypingCodes), "the keypad also skips held-key repeat")
    let largestTypingCodes = try TriggerHooks.requestedTypingCodes(["enabled":true,"mode":"typing","keyCodes":Array(TriggerHooks.allowedTypingCodes)])
    try check(largestTypingCodes == TriggerHooks.allowedTypingCodes, "full-size typing observers can include every allowed mapped position")
    try check(TriggerHooks.shouldTriggerTyping(type:.keyDown,code:0,flags:.maskShift,autorepeat:0,configured:typingCodes), "typing includes shifted letters")
    try check(!TriggerHooks.shouldTriggerTyping(type:.keyDown,code:0,flags:[],autorepeat:1,configured:typingCodes), "typing skips held-key repeat")
    try check(!TriggerHooks.shouldTriggerTyping(type:.keyUp,code:0,flags:[],autorepeat:0,configured:typingCodes), "typing release does not add waves")
    try check(!TriggerHooks.shouldTriggerTyping(type:.keyDown,code:0,flags:[],autorepeat:0,configured:typingCodes,synthetic:true), "posted shortcuts are not physical typing")
    try check(!TriggerHooks.shouldTriggerTyping(type:.keyDown,code:1,flags:[],autorepeat:0,configured:typingCodes), "only selected layout positions are observed")
    try check(TriggerHooks.shouldTriggerTyping(type:.flagsChanged,code:56,flags:CGEventFlags(rawValue:0x2|CGEventFlags.maskShift.rawValue),autorepeat:0,configured:typingCodes), "left shift press has its own position")
    try check(!TriggerHooks.shouldTriggerTyping(type:.flagsChanged,code:56,flags:CGEventFlags(rawValue:0x4|CGEventFlags.maskShift.rawValue),autorepeat:0,configured:typingCodes), "left shift release while right held does not retrigger")
    try check(TriggerHooks.shouldTriggerTyping(type:.flagsChanged,code:60,flags:CGEventFlags(rawValue:0x4|CGEventFlags.maskShift.rawValue),autorepeat:0,configured:typingCodes), "right shift independent position")
    try check(TriggerHooks.shouldTriggerTyping(type:.flagsChanged,code:57,flags:[],autorepeat:0,configured:typingCodes), "caps toggle can trigger while retaining keyboard behavior")
    for invalid:[String:Any] in [
        ["enabled":true,"mode":"typing","keyCodes":[]],
        ["enabled":true,"mode":"typing","keyCodes":[0,0]],
        ["enabled":true,"mode":"typing","keyCodes":[128]],
        ["enabled":true,"mode":"typing","keyCodes":[true]],
        ["enabled":true,"mode":"typing","keyCodes":[0],"suppress":true],
    ] {
        do { _ = try TriggerHooks.requestedTypingCodes(invalid); throw failure("SELF_TEST","invalid typing observer accepted") }
        catch let error as BridgeError { try check(error.code != "SELF_TEST", "typing observer rejects malformed or suppressing requests") }
    }
    try check(KeyHooks.allowedMonitorCodes == [18,19,20,21,23,22,45], "Codex shortcut allowlist remains separate")
    // Simulate an independent global listener: the chord remains down until
    // release, ends with no injected modifiers, and never releases a modifier
    // that the user was already physically holding. No system events are posted.
    for mask in 1..<32 {
        var requested: CGEventFlags = []
        for (index,pair) in ShortcutChord.modifiers.enumerated() where mask & (1 << index) != 0 { requested.insert(pair.0) }
        for bare in [false,true] {
            for baseline: CGEventFlags in [[],.maskControl,.maskShift] {
                let chord = ShortcutChord(code:2,flags:requested,modifierOnly:bare,alreadyHeld:baseline)
                let all = chord.down + chord.up
                try check((all.last?.flags ?? baseline) == baseline, "global hold restores pre-existing modifiers")
                try check(chord.down.filter{$0.type == .keyDown}.count == (bare ? 0 : 1), "one dictation keydown, none for bare modifiers")
                try check(chord.up.filter{$0.type == .keyUp}.count == (bare ? 0 : 1), "matching dictation release")
                try check(chord.up.filter{$0.type == .flagsChanged}.allSatisfy { step in
                    !ShortcutChord.modifiers.contains{ $0.1 == step.code && baseline.contains($0.0) }
                }, "user-held modifiers are never released")
            }
        }
    }
    try testKickLifecycle(check)
    try testAdditionalModelLifecycles(check)
    try testSharedFunctionInputLifecycle(check)
    try testConnectionRecoveryProbes(check)
    try testIdentifiedReadOnlyLifecycle(check)
    try testBoardSleepLifecycle(check)
    try testConnectionWakeLifecycle(check)
    try testAirLinkColorGuard(check)
    try testAirLinkLighting(check)
    try testAirLinkKeyRecovery(check)
    try testFirmwareUpgradeLifecycle(check)
    try testFunctionKeyLifecycle(check)
    for model in USBKeyboardModel.allCases where model != .air75 && model != .air65 {try testFunctionKeyLifecycle(check,model:model)}
    try testFunctionKeyRecoveryLifecycle(check,model:.air75)
    try testFunctionKeyRecoveryLifecycle(check,model:.kick75)
    emit(["ok": true, "selfTest": "passed", "checks": checks, "hardwareOpened": false, "inputMonitorOpened": false])
}

@main
enum HIDBridgeMain {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.contains("--self-test-firmware-update") {
            do {
                var count=0
                let check:(Bool,String) throws -> Void = {value,message in
                    guard value else {throw failure("SELF_TEST",message)};count+=1
                }
                try testAirLinkColorGuard(check)
                try testAirLinkLighting(check)
                try testAirLinkKeyRecovery(check)
                for model in USBKeyboardModel.allCases where model != .air65 {try testFunctionKeyLifecycle(check,model:model)}
                try testFunctionKeyRecoveryLifecycle(check,model:.air75)
                try testFunctionKeyRecoveryLifecycle(check,model:.kick75)
                try testFirmwareUpgradeLifecycle(check)
                emit(["ok":true,"selfTest":"firmware-update-passed","checks":count,"hardwareOpened":false,"inputMonitorOpened":false]);Darwin.exit(0)
            } catch {diagnostic("\(error)");Darwin.exit(1)}
        }
        if arguments.contains("--self-test") {
            do { try selfTest(); Darwin.exit(0) } catch { diagnostic("\(error)"); Darwin.exit(1) }
        }
        if arguments.contains("--help") {
            print("air75-hid-bridge [--backup /absolute/path.json] [--self-test]\nJSONL stdin/stdout. See native/PROTOCOL.md. HID opens only after connect or restore.")
            Darwin.exit(0)
        }
        var backupPath = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Air75 Studio/lighting-backup.json").path
        var index = 0
        while index < arguments.count {
            guard arguments[index] == "--backup", index + 1 < arguments.count, arguments[index + 1].hasPrefix("/") else {
                diagnostic("Use --backup followed by an absolute path."); Darwin.exit(64)
            }
            backupPath = arguments[index + 1]; index += 2
        }
        // Ignore SIGPIPE so shutdown can still restore when the parent closes stdout.
        signal(SIGPIPE, SIG_IGN)
        signal(SIGINT, SIG_IGN); signal(SIGTERM, SIG_IGN); signal(SIGHUP, SIG_IGN)
        let server = JSONServer(device: Air75Device(backupURL: URL(fileURLWithPath: backupPath)))
        let signals = [SIGINT, SIGTERM, SIGHUP].map { value -> DispatchSourceSignal in
            let source = DispatchSource.makeSignalSource(signal: value, queue: .main)
            source.setEventHandler { server.shutdown() }; source.resume(); return source
        }
        DispatchQueue.global(qos: .userInitiated).async {
            while let line = readLine(strippingNewline: true) {
                if line.utf8.count > 32768 {
                    DispatchQueue.main.async { emit(["id": NSNull(), "ok": false, "error": failure("REQUEST_TOO_LARGE", "A JSONL request must be smaller than 32 KiB.").json]) }
                    continue
                }
                do {
                    guard let command = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else {
                        throw failure("INVALID_JSON", "Every line must be a JSON object.")
                    }
                    DispatchQueue.main.async { server.enqueue(command) }
                } catch {
                    DispatchQueue.main.async { emit(["id": NSNull(), "ok": false, "error": failure("INVALID_JSON", "Invalid JSON request.").json]) }
                }
            }
            DispatchQueue.main.async { server.finishInput() }
        }
        withExtendedLifetime(signals) { CFRunLoopRun() }
    }
}
