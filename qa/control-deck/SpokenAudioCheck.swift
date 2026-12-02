import AVFoundation
import Foundation
import Speech

// A file-only acceptance check. Does not open a microphone or install speech models.
@main struct SpokenAudioCheck {
    static func main() async throws {
        guard CommandLine.arguments.count==2 else {throw CocoaError(.fileReadInvalidFileName)}
        let directory=URL(fileURLWithPath:CommandLine.arguments[1])
        let cases=[("normal","zh-CN","把截图放在 F 八"),("fast","zh-CN","帮我把鼠标侧键设置成语音输入"),("mixed-zh","zh-CN","把 Command Shift Y 设置成打开 Codex"),("mixed","en-US","Set Command Shift Y to open the clipboard"),("correction","zh-CN","把截图放到 F 九，哦不对，改成语音输入")]
        var rows=[[String:String]]()
        for (name,language,expected) in cases {
            var row=["case":name,"spoken":expected,"locale":language]
            if #available(macOS 26, *),SpeechTranscriber.isAvailable,
               let locale=await SpeechTranscriber.supportedLocale(equivalentTo:Locale(identifier:language)),
               await SpeechTranscriber.installedLocales.contains(where:{$0.identifier==locale.identifier}) {
                do {
                    let transcriber=SpeechTranscriber(locale:locale,transcriptionOptions:[],reportingOptions:[],attributeOptions:[])
                    let reader=Task {var parts=[String]();for try await result in transcriber.results {if result.isFinal {parts.append(String(result.text.characters))}};return parts.joined(separator:" ")}
                    let analyzer=SpeechAnalyzer(modules:[transcriber])
                    let audio=try AVAudioFile(forReading:directory.appendingPathComponent(name+".aiff"))
                    try await analyzer.start(inputAudioFile:audio,finishAfterFile:true)
                    let text=try await reader.value
                    row["transcript"]=text
                    row["status"]=text.isEmpty ? "recognizer returned no words":"on-device transcription from synthesized audio"
                } catch {row["status"]="recognition unavailable: "+error.localizedDescription}
            } else {row["status"]="on-device SpeechAnalyzer language asset unavailable in this environment"}
            rows.append(row)
        }
        let data=try JSONSerialization.data(withJSONObject:rows,options:[.prettyPrinted,.sortedKeys])
        try data.write(to:directory.appendingPathComponent("spoken.json"),options:.atomic)
    }
}
