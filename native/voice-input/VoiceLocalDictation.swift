import Foundation
import Speech
import AVFoundation

// Always transcribe the sealed recording. No command routing, prompt, remote
// endpoint, or download is used on the Apple path.
enum VoiceLocalDictation {
    enum Issue: LocalizedError {
        case permission, unavailable, empty
        var errorDescription: String? {
            switch self {
            case .permission: return "请在 Mac 上允许 NuPhy Lab 使用语音识别。"
            case .unavailable: return "本机听写不可用，请检查 Mac 听写语言和离线语音包。"
            case .empty: return "没有识别到有效文字，请再试一次。"
            }
        }
    }

    static func transcribe(_ url: URL, language: String) async throws -> String {
        try Task.checkCancellation()
        let locale = Locale(identifier: language)
        let text: String
        if #available(macOS 26, *), SpeechTranscriber.isAvailable,
           let match = await SpeechTranscriber.supportedLocale(equivalentTo: locale),
           await SpeechTranscriber.installedLocales.contains(where: { $0.identifier == match.identifier }) {
            text = try await analyze(url, locale: match)
        } else {
            text = try await LocalSpeechRequest().recognize(url, locale: locale)
        }
        try Task.checkCancellation()
        let result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else { throw Issue.empty }
        return result
    }

    @available(macOS 26, *)
    private static func analyze(_ url: URL, locale: Locale) async throws -> String {
        let file = try AVAudioFile(forReading: url)
        let module = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
        let analyzer = SpeechAnalyzer(modules: [module])
        let results = Task {
            var transcript = ""
            for try await segment in module.results where segment.isFinal {
                transcript += String(segment.text.characters)
            }
            return transcript
        }
        return try await withTaskCancellationHandler {
            do {
                try Task.checkCancellation()
                guard let end = try await analyzer.analyzeSequence(from: file) else { throw Issue.empty }
                try await analyzer.finalizeAndFinish(through: end)
                return try await results.value
            } catch {
                results.cancel()
                await analyzer.cancelAndFinishNow()
                throw error
            }
        } onCancel: {
            results.cancel()
            Task { await analyzer.cancelAndFinishNow() }
        }
    }
}

// On older systems use Apple's on-device mode only. A cancelled request
// must resume its waiter even when the speech service never calls back.
@MainActor private final class LocalSpeechRequest {
    private var task: SFSpeechRecognitionTask?
    private var waiter: CheckedContinuation<String, Error>?
    private var recognizer: SFSpeechRecognizer?

    func recognize(_ url: URL, locale: Locale) async throws -> String {
        try Task.checkCancellation()
        var status = SFSpeechRecognizer.authorizationStatus()
        if status == .notDetermined {
            status = await withCheckedContinuation { c in
                SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
            }
        }
        try Task.checkCancellation()
        guard status == .authorized else { throw VoiceLocalDictation.Issue.permission }
        guard let speech = SFSpeechRecognizer(locale: locale), speech.supportsOnDeviceRecognition,
              speech.isAvailable else { throw VoiceLocalDictation.Issue.unavailable }
        recognizer = speech
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        request.taskHint = .dictation
        defer { task?.cancel(); task = nil; recognizer = nil }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                waiter = continuation
                task = speech.recognitionTask(with: request) { [weak self] result, error in
                    let text = result?.isFinal == true ? result?.bestTranscription.formattedString : nil
                    guard text != nil || error != nil else { return }
                    Task { @MainActor in
                        if let text { self?.finish(.success(text)) }
                        else { self?.finish(.failure(VoiceLocalDictation.Issue.unavailable)) }
                    }
                }
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(CancellationError())) }
        }
    }
    private func finish(_ result: Result<String, Error>) {
        let pending = waiter
        waiter = nil
        pending?.resume(with: result)
    }
}
