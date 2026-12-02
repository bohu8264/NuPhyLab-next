import Foundation

struct DeckFault: LocalizedError {
    let zh: String, en: String
    init(_ zh: String, _ en: String) { self.zh = zh; self.en = en }
    var errorDescription: String? { en }
    func message(_ english: Bool) -> String { english ? en : zh }
    static let invalid = DeckFault("配置格式无效，请检查功能、键位和场景。", "Invalid configuration. Check the action, shortcut and scene.")
    static let stale = DeckFault("配置已改变，请重新预览。", "The configuration changed. Preview your changes again.")
    static let unavailable = DeckFault("当前设备或应用不支持此操作。", "This action is unavailable on the current device or app.")
}

struct DeckBinding: Codable, Hashable {
    var code: UInt32
    var mods: UInt64
    var mouse: UInt32?
}
struct DeckStep: Codable, Equatable {
    var action: String, argument: String?
    var wait: Int? // milliseconds before this step
    var continueOnError: Bool?
}
struct DeckCard: Codable, Equatable {
    var action: String
    var name = "", argument = "", icon = "", color = ""
    var scene = "all", scope = "global", application = "", group = "", notch = "none"
    var order = 0, size = 1, favorite = false
    var binding: DeckBinding?
    var steps: [DeckStep] = []
}
struct DeckScene: Codable, Equatable {
    var name: String
    var apps: [String] = []
    var columns = 3, mode = "temporary"
    var favorite = false
}
struct DeckConfig: Codable, Equatable {
    var cards: [String: DeckCard] = [:]
    var inputs: [String:DeckBinding]?
    var lights: DeckLightSettings?
    var scenes = ["default": DeckScene(name: "")]
    var defaultScene = "default", selected = "default", auto = true, locked = false, dynamicNotch = true
    static var initial: Self {
        var config = Self()
        for (i, id) in ["panel","screenshot","mic","volumeUp","settings","aiConfig"].enumerated() {
            var card = DeckCard(action: id)
            card.order = i
            if ["mic","volumeUp"].contains(id) { card.notch = "fixed" }
            config.cards[id] = card
        }
        return config
    }
    func active(_ bundle: String) -> String {
        if locked || !auto { return selected }
        return scenes.first(where: { $0.value.apps.contains(bundle) })?.key ?? defaultScene
    }
    func matches(_ card: DeckCard, app: String, scene: String, panel: Bool) -> Bool {
        switch card.scope {
        case "global": return true
        case "app": return !app.isEmpty && card.application == app
        case "scene": return card.scene == scene
        case "panel": return panel && (card.scene == "all" || card.scene == scene)
        default: return false
        }
    }
    func collision(_ a: DeckCard, _ b: DeckCard) -> Bool {
        guard let key = a.binding, key == b.binding else { return false }
        if a.scope == "app" && b.scope == "app" { return a.application == b.application }
        if ["scene","panel"].contains(a.scope), ["scene","panel"].contains(b.scope),
           a.scene != "all", b.scene != "all" { return a.scene == b.scene }
        return true
    }
    func visible(scene: String) -> [(key: String, value: DeckCard)] {
        cards.filter { $0.value.scene == "all" || $0.value.scene == scene }
            .sorted { ($0.value.order, $0.key) < ($1.value.order, $1.key) }
    }
}

struct DeckEdit: Codable {
    var kind: String, id: String?
    var name: String?, action: String?, argument: String?, key: String?, scope: String?, scene: String?
    var application: String?, group: String?, notch: String?, icon: String?, color: String?
    var size: Int?, order: Int?, favorite: Bool?, steps: [DeckStep]?
    var apps: [String]?, columns: Int?, mode: String?, value: String?
}
struct DeckPlan: Codable {
    var edits: [DeckEdit]?
    var question: String?, recommended: Bool?
}
struct DeckHistory: Codable {
    var id: String, date: Date, source: String
    var before: DeckConfig, after: DeckConfig
    var requestKey: String?
}
struct DeckFile: Codable {
    var version = 1, revision = 0
    var config = DeckConfig.initial
    var history: [DeckHistory] = []
}
struct DeckPreview {
    var id = UUID().uuidString
    var revision: Int, config: DeckConfig, rows: [String], warnings: [String]
    var source: String
    var requestKey: String?
}

enum DeckCodec {
    static func object<T: Encodable>(_ value: T) throws -> [String:Any] {
        let data = try JSONEncoder().encode(value)
        guard let result = try JSONSerialization.jsonObject(with:data) as? [String:Any] else { throw DeckFault.invalid }
        return result
    }
    static func decode<T: Decodable>(_ type: T.Type, _ object: Any) throws -> T {
        let data = try JSONSerialization.data(withJSONObject:object)
        guard data.count <= 524288 else { throw DeckFault.invalid }
        return try JSONDecoder().decode(type, from:data)
    }
    // Only the fields touched by the original edit are reverted. A later edit to
    // the same field blocks the undo, including edits to a since-created card.
    static func reverse(before: Any?, after: Any?, now: Any?) throws -> Any? {
        func equal(_ x: Any?, _ y: Any?) -> Bool {
            if x == nil { return y == nil }
            guard let x = x as? NSObject, let y else { return false }
            return x.isEqual(y)
        }
        if equal(before, after) { return now }
        if equal(after, now) { return before }
        if let b = before as? [String:Any], let a = after as? [String:Any], var n = now as? [String:Any] {
            for key in Set(b.keys).union(a.keys) {
                n[key] = try reverse(before:b[key], after:a[key], now:n[key])
            }
            return n
        }
        throw DeckFault("同一项后来又被修改，请先检查当前设置。", "This setting was edited again. Review its current value before restoring it.")
    }
}

final class DeckStore {
    let url: URL
    private(set) var file: DeckFile
    init(url: URL) throws {
        self.url = url
        if FileManager.default.fileExists(atPath:url.path) {
            guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max) <= 16*1024*1024 else { throw DeckFault.invalid }
            let data = try Data(contentsOf:url)
            guard data.count <= 16*1024*1024 else { throw DeckFault.invalid }
            file = try JSONDecoder().decode(DeckFile.self, from:data)
            guard file.version == 1 else { throw DeckFault.invalid }
        } else { file = DeckFile() }
    }
    func commit(_ preview: DeckPreview) throws {
        guard preview.revision == file.revision else { throw DeckFault.stale }
        if preview.config == file.config { return }
        var next = file
        next.history.append(DeckHistory(id:UUID().uuidString, date:Date(), source:preview.source,
                                        before:file.config, after:preview.config,requestKey:preview.requestKey))
        next.history = Array(next.history.suffix(20))
        next.config = preview.config
        next.revision += 1
        let data = try JSONEncoder().encode(next)
        guard data.count <= 16*1024*1024 else { throw DeckFault.invalid }
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(), withIntermediateDirectories:true)
        // A second process or a restored backup may have updated the disk file.
        let coordinator=NSFileCoordinator()
        var coordinationError:NSError?, writeError:Error?
        coordinator.coordinate(writingItemAt:url,options:.forReplacing,error:&coordinationError) { destination in
            do {
                if FileManager.default.fileExists(atPath:destination.path) {
                    let existing=try Data(contentsOf:destination)
                    let disk=try JSONDecoder().decode(DeckFile.self,from:existing)
                    guard disk.revision==file.revision,disk.config==file.config,disk.history.last?.id==file.history.last?.id else { throw DeckFault.stale }
                    try existing.write(to:destination.appendingPathExtension("backup"),options:.atomic)
                } else {
                    guard file.revision==0 else { throw DeckFault.stale }
                    try JSONEncoder().encode(file).write(to:destination.appendingPathExtension("backup"),options:.atomic)
                }
                try data.write(to:destination,options:.atomic)
                let stored=try Data(contentsOf:destination)
                guard stored==data else { throw DeckFault.invalid }
                file=next
            } catch { writeError=error }
        }
        if let error=coordinationError { throw error }; if let error=writeError { throw error }

    }
    func restored(_ id: String) throws -> DeckConfig {
        guard let h = file.history.first(where: { $0.id == id }) else { throw DeckFault.stale }
        let result = try DeckCodec.reverse(before:DeckCodec.object(h.before), after:DeckCodec.object(h.after),
                                            now:DeckCodec.object(file.config))
        guard let object = result else { throw DeckFault.invalid }
        return try DeckCodec.decode(DeckConfig.self, object)
    }
}
