import Foundation

@MainActor final class LightingDesigner {
    private var activeID: String?
    private var task: Task<Void, Never>?

    func cancel() {
        activeID = nil
        task?.cancel()
        task = nil
    }

    private func scope(_ config: AIConfiguration?) -> String? {
        guard let config, !config.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let account = try? config.credentialAccount() else { return nil }
        return account + "|" + config.model
    }

    func handle(_ body: [String:Any], english: Bool, configuration: @escaping () -> AIConfiguration?,
                request: @escaping (AIConfiguration, AIRequestPrompt, [AIImageAttachment]) async throws -> String,
                reply: @escaping (Any?, String?) -> Void) {
        let config = configuration()
        switch body["op"] as? String {
        case "status":
            reply(["model":config?.model ?? "", "scope":scope(config) ?? ""],nil)
        case "cancel":
            if let id = body["id"] as? String, id == activeID { cancel() }
            reply(true,nil)
        case "generate":
            guard var config, let destination = scope(config), body["scope"] as? String == destination else {
                reply(nil,english ? "Choose a model in Models & API, then try again." : "请在「模型与 API」中确认模型后重试。"); return
            }
            guard let id = body["id"] as? String, UUID(uuidString:id) != nil,
                  let text = (body["prompt"] as? String)?.trimmingCharacters(in:.whitespacesAndNewlines),
                  !text.isEmpty, text.utf16.count <= 2000,
                  let layout = Self.describeLayout(body) else {
                reply(nil,english ? "Enter a lighting description and try again." : "请输入灯效描述后重试。"); return
            }
            cancel()
            activeID = id
            config.maximumOutputTokens = min(config.maximumOutputTokens,4096)
            let feedback = (body["feedback"] as? String).flatMap { Self.corrections[$0] }
            let specification = Self.instructions + "\n" + layout + (feedback.map { "\nPrevious attempt: " + $0 } ?? "")
            let prompt = AIRequestPrompt(system:specification,
                                         user:text,prefersJSONObject:true)
            task = Task { @MainActor in
                defer { if activeID == id { activeID = nil; task = nil } }
                do {
                    let result = try await request(config,prompt,[])
                    try Task.checkCancellation()
                    guard activeID == id, scope(configuration()) == destination else { throw CancellationError() }
                    guard result.utf8.count <= 16384 else { throw AIError.responseTooLarge }
                    reply(result,nil)
                } catch is CancellationError {
                    reply(nil,english ? "Generation cancelled." : "已取消生成。")
                } catch AIError.incompleteResponse {
                    reply(nil,english ? "The model stopped before finishing the lighting effect. Try a shorter description and generate again." :
                        "模型还没生成完整灯效就停止了。请简化描述后重试。")
                } catch AIError.emptyResponse {
                    reply(nil,english ? "The model returned no lighting effect. Try generating again." :
                        "模型没有返回灯效。请重新生成。")
                } catch let issue as AIError {
                    reply(nil,LabText.modelError(issue,language:english ? .en : .zh))
                } catch {
                    reply(nil,english ? "Check the saved API key in Models & API and try again." : "请在「模型与 API」中检查已保存的 API Key 后重试。")
                }
            }
        default: reply(nil,"Unknown lighting design operation")
        }
    }

    private static func validKey(_ value:String) -> Bool {
        !value.isEmpty && value.utf8.count <= 32 && value.unicodeScalars.allSatisfy(CharacterSet.alphanumerics.contains)
    }

    private static func describeLayout(_ body:[String:Any]) -> String? {
        guard let raw = body["layout"] else {
            guard let keys = body["keys"] as? [String], (1...128).contains(keys.count),
                  keys.allSatisfy(validKey) else { return nil }
            return "Available key codes: " + keys.joined(separator:",")
        }
        guard let layout = raw as? [String:Any],
              let model = layout["model"] as? String, model.utf8.count <= 32,
              model.range(of:"^[a-z0-9-]+$",options:.regularExpression) != nil,
              let columns = layout["pixelColumns"] as? Int, (1...13).contains(columns),
              let pixelRows = layout["pixelRows"] as? Int,
              let rows = layout["rows"] as? [[[Any]]], (4...7).contains(rows.count), pixelRows == rows.count-1 else { return nil }
        var seen = Set<String>()
        var lines:[String] = []
        for row in rows {
            guard (1...32).contains(row.count) else { return nil }
            var values:[String] = []
            for key in row {
                guard key.count == 2, let code = key[0] as? String, validKey(code),
                      let x = key[1] as? Int, (0...320).contains(x), seen.insert(code).inserted else { return nil }
                values.append("\(code)@\(x)")
            }
            lines.append(values.joined(separator:" "))
        }
        guard seen.count <= 128 else { return nil }
        if let legends = layout["keycapLegends"] as? [String:String] {
            guard legends.count <= seen.count, legends.allSatisfy({ code, label in
                seen.contains(code) && !label.isEmpty && label.count <= 5 && label.unicodeScalars.allSatisfy {
                    CharacterSet.alphanumerics.contains($0) || CharacterSet.punctuationCharacters.contains($0)
                        || CharacterSet.symbols.contains($0) || $0 == " "
                }
            }) else { return nil }
            lines.append("For keys named by the user, match the printed legend to its physical code. "
                + legends.keys.sorted().map { "\($0)=\(legends[$0]!)" }.joined(separator:" "))
        }
        return """
        Layout \(model). Pixel canvas: \(columns) columns by \(pixelRows) rows in the typing area.
        Available key codes: physical rows from top to bottom, followed by x-coordinate in tenths of a key.
        \(lines.joined(separator:"\n"))
        """
    }

    private static let corrections = [
        "keys":"Use only the key codes and groups that exist on this layout.",
        "color":"Include every explicitly requested HEX color in the right layer.",
        "gradient":"Use pattern gradient or radial. Include all requested colors in order, or one color for a monochrome brightness gradient.",
        "shape":"Draw the requested shape as a recognizable pixel layer.",
        "movement":"Include directional scroll, chase, or move. For a moving object, draw it in pixels and use move.",
        "breathing":"Set motion to breathe on the part that should breathe.",
        "flashing":"Set blink or twinkle on the part that should flash.",
    ]

    private static let instructions = """
    Translate the user's description into a keyboard lighting design. Return one JSON object:
    {"version":2,"name":"short name in the user's language","loop":true,"brightness":100,"steps":[{"duration":2400,"layers":[{"palette":["#207BFF"]}]}]}.
    Steps are sequential; use only one step for simultaneous effects. duration is an integer in ms (160–10000),
    and each step can have up to 8 layers. Set loop false for an effect that plays once. Use specified timing and brightness.
    Layers paint in order onto black. Use separate layers when different parts have different colors or movement.
    Each layer has palette (1–6 exact #RRGGBB colors), optional region (all, left, right, center, top, bottom, topRow, bottomRow),
    optional keys (listed key codes or letters, numbers, function, arrows, wasd, numpad, modifiers), and optional
    pattern (solid, gradient, bands, radial). Gradient uses the specified colors in order. With one color and gradient or
    radial, Lab varies the brightness without changing the hue. Solid uses only the first color.
    Set motion independently per layer: still (default), breathe (periodic dimming), blink (on/off), twinkle (each key),
    scroll (move the palette without dimming), chase (narrow beam), or move (translate a drawn shape).
    direction (right, left, up, down) sets spatial gradient order and travel direction. cycles (1–6) counts repeats within the step.
    For a symbol, object, or silhouette, use pixels: equal-width rows of '.' (transparent) or digits 1–6 (palette indices).
    Draw a recognizable shape that fits the given pixel canvas. A small shape is centered in its region. For a shape in motion,
    set motion to move on that pixel layer. Pixel layers use solid and omit keys. Dark areas stay black unless another layer paints them.
    Example "blue fades to purple and moves left; Space stays white":
    {"version":2,"name":"Purple Drift","steps":[{"duration":3000,"layers":[{"palette":["#217CFF","#9D35E8"],"pattern":"gradient","motion":"scroll","direction":"left"},{"keys":["Space"],"palette":["#FFFFFF"]}]}]}.
    Example "a two-color arrow moves right":
    {"version":2,"name":"Arrow","steps":[{"duration":2600,"layers":[{"palette":["#00CED1","#FFCF33"],"pixels":["...2.","11122","...2."],"motion":"move"}]}]}.
    Before returning JSON, check the user's actual colors, color order, directions, areas, named keys, motion and timing.
    Use defaults only for unspecified details. A request for moving colors must animate; requested objects should have a visual shape.
    Keep specified keys and regions off. Do not output prose, scripts, LED indices or device commands.
    """
}
