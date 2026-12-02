import Foundation

// Each instance is a separate in-memory physical board. Even when both attach
// to the same port, their lighting state, sleep settings and keymaps differ.
private final class Board {
    let serial: String
    let model: USBKeyboardModel
    let firmware: [UInt8]
    let factory: [Int]
    let initialLight: [UInt8]
    let initialSleep: [UInt8]
    var light: [UInt8]
    var sleep: [UInt8]
    var keys: [Int]
    var writes: [UInt8] = []
    var rejectSideWrite = false

    init(_ serial: String, accent: UInt8, model: USBKeyboardModel = .air75) {
        self.serial = serial
        self.model = model
        firmware = model == .kick75 ? [18,0,4,170,6,0,0,0] : [0,0,2,170,7,0,0,0]
        var layer = [Int](repeating: 0, count: model.keymapKeyCount)
        layer.replaceSubrange(1...12, with: [105,106,32262,32263,32264,32278,172,174,171,168,170,169])
        layer[30] = Int(accent)
        factory = layer
        keys = layer
        initialLight = model == .kick75
            ? [6,25,4,0,1,0,0,1,64,2,60,0,1,0,255,0,0]
            : [6,60,2,0,1,0,255,255,255,4,accent,2,1,0,accent,0,0,0,0,0,0,0]
        light = initialLight
        initialSleep = [1,accent,30,97]
        sleep = initialSleep
    }

    func exchange(_ frame: [UInt8]) throws -> [UInt8] {
        let op = frame[1], n = Int(frame[4]), offset = Int(frame[5]) | Int(frame[6]) << 8
        let value = Array(frame[8..<(8+n)])
        let payload: [UInt8]
        switch op {
        case 0xa1: payload = firmware
        case 0xa0: payload = [0,8,4,6,model.columns,2,0,0]
        case 0xd1: payload = [UInt8(model.totalCount)]
        case 0xd5: payload = Array(light.prefix(n))
        case 0xd2: payload = [UInt8](repeating: 0, count: n)
        case 0xf3: payload = sleep
        case 0xb1, 0xb2:
            let bytesPerLayer = model.keymapKeyCount * 2
            var layer = op == 0xb1 ? factory : keys
            if offset / bytesPerLayer == 4 { layer.replaceSubrange(1...12, with: 58...69) }
            let bytes = layer.flatMap { [UInt8($0 >> 8), UInt8($0 & 255)] }
            let start = offset % bytesPerLayer
            payload = Array(bytes[start..<(start+n)])
        case 0xb3:
            guard n == 2, offset == 8 else { throw failure("FIXTURE", "unexpected key edit") }
            keys[offset/2] = Int(value[0]) << 8 | Int(value[1])
            writes.append(op); payload = value
        case 0xd6:
            guard offset == 9, n == 8 else { throw failure("FIXTURE", "unexpected lighting edit") }
            if rejectSideWrite { throw failure("WRITE_DENIED", "simulated write failed") }
            light.replaceSubrange(offset..<(offset+n), with: value)
            writes.append(op); payload = value
        case 0xf5:
            guard n == 1, offset == 0 else { throw failure("FIXTURE", "unexpected sleep edit") }
            sleep[0] = value[0]
            writes.append(op); payload = value
        default: throw failure("FIXTURE", "unexpected simulated operation \(op)")
        }
        var reply = [UInt8](repeating: 0, count: 64)
        reply[0] = 0xaa; reply[1] = op
        reply.replaceSubrange(4..<8, with: frame[4..<8])
        reply.replaceSubrange(8..<(8+n), with: payload)
        reply[3] = S4.checksum(reply)
        return reply
    }
}

private final class Checks {
    var count = 0
    let fm = FileManager.default

    func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        guard try condition() else { throw failure("CHECK", message) }
        count += 1
    }

    func lease(_ device: Air75Device) throws {
        _ = try device.setSide(color: [0,40,50], brightness: 74, expectedProfile: 0)
        _ = try device.acquireBoardSleepLease(expectedProfile: 0)
        _ = try device.prepareFunctionKey()
    }

    func files(_ device: Air75Device) throws -> [URL:Data] {
        var result: [URL:Data] = [:]
        for url in [device.journals.url(0), device.boardSleepJournal.url, device.functionKeyBackupURL] {
            result[url] = try Data(contentsOf: url)
        }
        return result
    }

    func unchanged(_ original: [URL:Data]) throws {
        for (url, bytes) in original { try check(Data(contentsOf: url) == bytes, "lost or replaced \(url.lastPathComponent)") }
    }

    func recover(_ device: Air75Device, board: Board) throws {
        _ = try device.restore(expectedProfile: 0)
        try check(board.light == board.initialLight && board.sleep == board.initialSleep, "wrong board light/sleep restored")
        if device.hasFunctionKeyBackup {
            let preview = try device.previewFunctionKeyRecovery()
            guard let token = preview["token"] as? String else { throw failure("CHECK", "missing key recovery preview token") }
            try check(preview["canConfirm"] as? Bool == true, "valid original keymap not recoverable")
            _ = try device.confirmFunctionKeyRecovery(["sameKeyboard":true, "token":token])
        }
        try check(board.keys == board.factory, "wrong original keymap restored")
        try check(!device.recoveryPending && !device.boardSleepLeasePending && !device.hasFunctionKeyBackup, "verified recovery left pending records")
    }

    func legacyAndSwap(_ directory: URL, old: Board, new: Board) throws -> [String:Data] {
        // Generate the actual Codable snapshots, then recreate their flat, pre-upgrade paths.
        let oldFormat = Air75Device(backupURL: directory.appendingPathComponent("seed/lighting-backup.json"),
            testSerial: {old.serial}, testExchange: old.exchange)
        _ = try oldFormat.connect()
        try lease(oldFormat)
        let original = try files(oldFormat)
        oldFormat.didRemove()
        let flatDir = directory.appendingPathComponent("legacy")
        try fm.createDirectory(at: flatDir, withIntermediateDirectories: true)
        var flat: [URL:Data] = [:]
        for (source, bytes) in original {
            let dest = flatDir.appendingPathComponent(source.lastPathComponent)
            try bytes.write(to: dest); flat[dest] = bytes
        }
        let base = flatDir.appendingPathComponent("lighting-backup.json")
        var attached = new
        let device = Air75Device(backupURL: base, testLocation: {42}, testSerial: {attached.serial}, testExchange: {try attached.exchange($0)})
        let first = try device.connect()
        try check(first["protocolReady"] as? Bool == true, "old keyboard history blocked the new keyboard")
        try check(!device.recoveryPending && !device.hasFunctionKeyBackup && !device.boardSleepLeasePending && new.writes.isEmpty, "new keyboard inherited old recoveries")
        try unchanged(flat)
        try lease(device)
        let newFiles = try files(device)
        try check(Set(flat.keys).isDisjoint(with: newFiles.keys), "A and B share a file")
        try unchanged(flat)
        device.didRemove()
        attached = old
        let oldWrites = old.writes
        _ = try device.connect()
        try check(old.writes == oldWrites, "reconnect wrote before explicit restoration")
        try check(device.recoveryPending && device.boardSleepLeasePending && device.hasFunctionKeyBackup, "old keyboard lost a pending recovery")
        try unchanged(flat)
        old.rejectSideWrite = true
        do {
            _ = try device.restoreSide(expectedProfile: 0)
            throw failure("CHECK", "failed USB restore was reported as successful")
        } catch let error as BridgeError { try check(error.code == "WRITE_DENIED", "wrong injected failure: \(error)") }
        old.rejectSideWrite = false
        try unchanged(flat)
        try unchanged(newFiles)
        try recover(device, board: old)
        try unchanged(newFiles)
        device.didRemove()
        // Fresh process with the second keyboard plugged in, after A was restored.
        let reopened = Air75Device(backupURL: base, testLocation: {42}, testSerial: {new.serial}, testExchange: new.exchange)
        _ = try reopened.connect()
        try check(try files(reopened) == newFiles, "B's originals disappeared or changed namespace after A was restored")
        try recover(reopened, board: new)
        try check(old.light == old.initialLight && old.keys == old.factory, "recovering B disturbed A")
        return Dictionary(uniqueKeysWithValues: flat.map { ($0.key.lastPathComponent,$0.value) })
    }

    func legacyEdges(_ directory: URL, files: [String:Data], old: Board, new: Board) throws {
        let light = "lighting-backup.profile-0.json", sleep = "board-sleep-backup.json", key = "function-key-backup.json"
        guard let lightingData = files[light], let sleepData = files[sleep], let keyData = files[key] else {
            throw failure("CHECK", "missing expected legacy files")
        }
        func fixture(_ name: String, _ records: [String:Data]) throws -> URL {
            let folder = directory.appendingPathComponent(name)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            for (file, data) in records { try data.write(to: folder.appendingPathComponent(file)) }
            return folder.appendingPathComponent("lighting-backup.json")
        }
        func changed(_ bytes: Data, _ field: String, _ value: Any?) throws -> Data {
            var record = try JSONSerialization.jsonObject(with: bytes) as! [String:Any]
            record[field] = value
            return try JSONSerialization.data(withJSONObject: record)
        }
        func rejected(_ base: URL) throws {
            let sample = base.deletingLastPathComponent().lastPathComponent
            do {
                _ = try Air75JournalScope.select(base:base,serial:new.serial)
                throw failure("CHECK", "uncertain legacy identity was bypassed in \(sample)")
            } catch let error as BridgeError {
                try check(error.code == "BACKUP_SCOPE_UNCERTAIN", "\(sample): \(error)")
            }
        }
        for (name, records) in [
            ("mixed", [light:lightingData, sleep:try changed(sleepData,"serial",new.serial)]),
            ("anonymous", [light:try changed(lightingData,"serial",""), sleep:sleepData]),
            ("anonymous-light-only", [light:try changed(lightingData,"serial","")]),
            ("anonymous-sleep-only", [sleep:try changed(sleepData,"serial","")]),
            ("corrupt", [light:lightingData, key:Data("{broken".utf8)]),
            ("missing-id", [light:try changed(lightingData,"serial",nil)]),
            ("partial-record", [light:Data("{\"serial\":\"001122AABBCC\"}".utf8)]),
            ("foreign-product", [sleep:try changed(sleepData,"productID",0x1026)])
        ] {
            let base = try fixture(name, records)
            try rejected(base)
            if name.hasPrefix("anonymous-") {
                let board = Board(new.serial,accent:47)
                let guarded = Air75Device(backupURL:base,testSerial:{board.serial},testExchange:board.exchange)
                _ = try? guarded.connect()
                _ = try? guarded.setSide(color:[64,0,16],brightness:50)
                _ = try? guarded.acquireBoardSleepLease()
                try check(board.writes.isEmpty, "an anonymous original permitted a new lighting or sleep lease")
            }
            for (file,data) in records {
                try check(Data(contentsOf: base.deletingLastPathComponent().appendingPathComponent(file)) == data,
                          "uncertain identity changed or removed original in \(name)")
            }
            // Repair the synthetic file(s), then retry against the same directory.
            for file in records.keys { try fm.removeItem(at:base.deletingLastPathComponent().appendingPathComponent(file)) }
            try lightingData.write(to:base.deletingLastPathComponent().appendingPathComponent(light))
            try check(Air75JournalScope.select(base:base,serial:new.serial) != base, "failed selection was not retryable")
        }
        let symlinkBase = try fixture("symlink", [:])
        let external = directory.appendingPathComponent("outside-record.json")
        try lightingData.write(to: external)
        let link = symlinkBase.deletingLastPathComponent().appendingPathComponent(light)
        try fm.createSymbolicLink(at: link, withDestinationURL: external)
        try rejected(symlinkBase)
        try check(fm.destinationOfSymbolicLink(atPath:link.path) == external.path && Data(contentsOf:external) == lightingData,
                  "symlink or target changed")

        // Every historical source can identify the owner by itself. Either board can arrive first.
        let win = try changed(lightingData,"lightingProfile",1)
        let legacy = try changed(lightingData,"lightingProfile",nil)
        for (index, entry) in [(sleep,sleepData),(key,keyData),("lighting-backup.profile-1.json",win),("lighting-backup.json",legacy)].enumerated() {
            let base = try fixture("one-\(index)", [entry.0:entry.1])
            let second = try Air75JournalScope.select(base:base,serial:new.serial)
            try check(second != base && Air75JournalScope.select(base:base,serial:old.serial) == base,
                      "incorrect scope when only \(entry.0) identifies A")
            try check(Data(contentsOf:base.deletingLastPathComponent().appendingPathComponent(entry.0)) == entry.1,
                      "select changed an original in place")
        }
        let empty = try fixture("empty", [:])
        let first = try Air75JournalScope.select(base:empty,serial:old.serial)
        let second = try Air75JournalScope.select(base:empty,serial:new.serial)
        try check(first == empty && first != second && Air75JournalScope.select(base:empty,serial:old.serial) == first,
                  "fresh stable owners collided or changed after reopening")
        let marker = empty.deletingPathExtension().appendingPathExtension("air75-owner.json")
        let owner = try Data(contentsOf:marker)
        let damaged = Data("broken owner metadata".utf8)
        try damaged.write(to:marker)
        try rejected(empty)
        try check(Data(contentsOf:marker) == damaged, "failed to retain a damaged owner marker")
        try owner.write(to:marker)
        let otherDir = second.deletingLastPathComponent()
        try fm.createDirectory(at:otherDir, withIntermediateDirectories:true)
        let foreign = otherDir.appendingPathComponent(key)
        try keyData.write(to:foreign) // A's valid journal placed in B's directory
        try rejected(empty)
        try check(Data(contentsOf:foreign) == keyData && Data(contentsOf:marker) == owner, "a conflicting scoped original was moved or discarded")

        let genericBase = try fixture("generic", files)
        for serial in ["", "012345ABCDEF", "000000000000"] {
            try check(!Air75JournalScope.trusted(serial), "placeholder USB serial qualified as a stable identity")
            let generic = Board(serial, accent: 13)
            let device = Air75Device(backupURL:genericBase, testLocation:{42}, testSerial:{serial}, testExchange:generic.exchange)
            _ = try? device.connect()
            _ = try? device.restore(expectedProfile:0)
            _ = try? device.releaseBoardSleepLease()
            try check(generic.writes.isEmpty && generic.light == generic.initialLight && generic.sleep == generic.initialSleep,
                      "unqualified serial restored a stable keyboard's settings")
        }
        for (filename,bytes) in files {
            try check(Data(contentsOf:genericBase.deletingLastPathComponent().appendingPathComponent(filename)) == bytes, "generic device consumed an original")
        }
        let other = Board(old.serial, accent: 29, model: .kick75)
        let kick = Air75Device(backupURL:genericBase, testModel:.kick75, testSerial:{other.serial}, testExchange:other.exchange)
        let status = try kick.connect()
        try check(status["protocolReady"] as? Bool == true && !kick.hasPendingBackups && !kick.hasFunctionKeyBackup && !kick.boardSleepLeasePending,
                  "another model inherited Air75 recovery")
        try check(kick.journals.legacyURL.path.contains("devices/kick75"), "another model's existing namespace changed")

        // Pre-AIRLINK F4-only snapshots were saved with the generic USB string.
        // The documented upgrade path requires a full keymap match and a user confirmation.
        let oldKey = try changed(changed(keyData,"serial","NuPhy Keybord 0720"),"firmware",[23,0,1,170,6,0])
        let keysOnly = try fixture("f4-only", [key:oldKey])
        let keyFile = keysOnly.deletingLastPathComponent().appendingPathComponent(key)
        let wrong = Board(new.serial,accent:47)
        wrong.keys[4] = 61
        let otherDevice = Air75Device(backupURL:keysOnly,testSerial:{wrong.serial},testExchange:wrong.exchange)
        _ = try otherDevice.connect()
        let mismatch = try otherDevice.previewFunctionKeyRecovery()
        try check(mismatch["canConfirm"] as? Bool == false && wrong.writes.isEmpty && Data(contentsOf:keyFile) == oldKey,
                  "another keyboard could confirm or changed an old F4 record")
        let matching = Board(old.serial,accent:19)
        matching.keys[4] = 61
        let upgraded = Air75Device(backupURL:keysOnly,testSerial:{matching.serial},testExchange:matching.exchange)
        _ = try upgraded.connect()
        try check(upgraded.functionKeyBackupURL == keyFile, "wrong F4-only compatibility path")
        _ = try upgraded.setSide(color:[0,100,200], brightness:65)
        _ = try upgraded.acquireBoardSleepLease()
        try check(upgraded.backupURL.deletingLastPathComponent() != keyFile.deletingLastPathComponent() &&
                  upgraded.boardSleepJournal.url.deletingLastPathComponent() != keyFile.deletingLastPathComponent(),
                  "new RGB or sleep leases were written into the legacy F4 directory")
        let preview = try upgraded.previewFunctionKeyRecovery()
        try check(!matching.writes.contains(0xb3) && Data(contentsOf:keyFile) == oldKey, "upgrade automatically modified F4")
        guard preview["canConfirm"] as? Bool == true, let token = preview["token"] as? String else {
            throw failure("CHECK", "upgraded Air75 hid the previous firmware's verifiable F4-only original")
        }
        do {
            _ = try upgraded.confirmFunctionKeyRecovery(["sameKeyboard":false,"token":token])
            throw failure("CHECK","missing physical confirmation accepted")
        } catch let error as BridgeError {
            try check(error.code == "KEY_RECOVERY_CONFIRMATION" && !matching.writes.contains(0xb3), "F4 restored before physical confirmation")
        }
        let result = try upgraded.confirmFunctionKeyRecovery(["sameKeyboard":true,"token":token])
        try check(result["verified"] as? Bool == true && matching.writes.filter({$0 == 0xb3}).count == 1 && matching.keys == matching.factory,
                  "confirmed legacy F4 didn't restore exactly once")
        let history = keyFile.deletingLastPathComponent().appendingPathComponent("key-recovery-history")
        let archives = try fm.contentsOfDirectory(at: history, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" && !$0.lastPathComponent.hasSuffix(".audit.json") }
        try check(archives.count == 1 && Data(contentsOf:archives[0]) == oldKey && !fm.fileExists(atPath:keyFile.path),
                  "confirmed F4 original was not archived byte-for-byte")
        _ = try upgraded.prepareFunctionKey()
        try check(upgraded.functionKeyBackupURL.deletingLastPathComponent() == upgraded.backupURL.deletingLastPathComponent() &&
                  !fm.fileExists(atPath:keyFile.path), "new F4 lease was written into the previous firmware's directory")
        _ = try upgraded.restoreFunctionKey()
        try recover(upgraded, board:matching)
    }
}

@main
private enum Air75RecoveryIdentityChecks {
    static func run() throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let checks = Checks()
        let old = Board("001122AABBCC", accent: 19)
        let new = Board("112233DDEEFF", accent: 47)
        let records = try checks.legacyAndSwap(directory, old: old, new: new)
        try checks.legacyEdges(directory, files: records, old: old, new: new)
        print("{\"checks\":\(checks.count),\"complete\":true,\"hardwareOpened\":false}")
    }
    static func main() {
        do { try run() }
        catch { diagnostic("Recovery identity test failed: \(error)"); exit(1) }
    }
}
