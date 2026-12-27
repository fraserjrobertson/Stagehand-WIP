import AVFoundation
import Foundation
import Speech

// MARK: - Preflight: local-only or clearly unavailable

public enum SpeechAuthorization: String, Sendable { case authorized, denied, restricted, notDetermined }

/// What the system offers, read without prompting. Injected so the decision can be tested without a mic.
public protocol SpeechEnvironment: Sendable {
    func authorization() -> SpeechAuthorization
    func supportedLocales() -> [String]
    /// Whether this exact locale can be recognised on this Mac without a server.
    func supportsOnDevice(_ locale: String) -> Bool
    func available(_ locale: String) -> Bool
}

public enum SpeechPreflight: Equatable, Sendable {
    case ready(locale: String)
    case unavailable(String)

    /// Listening is allowed only for the locale asked for, recognised on this Mac. No other language is
    /// swapped in, and no server is used: anything else is "unavailable" with the reason.
    public static func check(locale: String, in env: SpeechEnvironment) -> SpeechPreflight {
        switch env.authorization() {
        case .authorized: break
        case .notDetermined: return .unavailable("Speech recognition hasn’t been allowed yet. Use Allow Speech Recognition, or type instead.")
        case .denied, .restricted: return .unavailable("Speech recognition is turned off for this app in System Settings. Type instead.")
        }
        let want = locale.replacingOccurrences(of: "_", with: "-").lowercased()
        guard let exact = env.supportedLocales().first(where: { $0.replacingOccurrences(of: "_", with: "-").lowercased() == want }) else {
            return .unavailable("\(locale) isn’t a language this Mac recognises. Choose another; none is chosen for you.")
        }
        guard env.supportsOnDevice(exact) else {
            return .unavailable("\(exact) can’t be recognised on this Mac without a server, so listening stays off.")
        }
        guard env.available(exact) else { return .unavailable("The recogniser for \(exact) isn’t available right now.") }
        return .ready(locale: exact)
    }
}

/// The real system, read only: none of these calls asks for permission.
public struct SystemSpeechEnvironment: SpeechEnvironment {
    public init() {}
    public func authorization() -> SpeechAuthorization {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return .authorized
        case .denied: return .denied
        case .restricted: return .restricted
        case .notDetermined: return .notDetermined
        @unknown default: return .restricted
        }
    }
    public func supportedLocales() -> [String] { SFSpeechRecognizer.supportedLocales().map(\.identifier).sorted() }
    public func supportsOnDevice(_ locale: String) -> Bool { SFSpeechRecognizer(locale: Locale(identifier: locale))?.supportsOnDeviceRecognition ?? false }
    public func available(_ locale: String) -> Bool { SFSpeechRecognizer(locale: Locale(identifier: locale))?.isAvailable ?? false }
}

// MARK: - Listening (only after an explicit Start, only after a ready preflight)

/// Phrases heard on this Mac. Every request requires on-device recognition; if that can't be had, it
/// doesn't start. Audio is never stored.
@MainActor
public final class LocalListener {
    public private(set) var listening = false
    /// A stable phrase: its text, when it started and when the recogniser settled (session clock).
    public var onPhrase: ((Utterance) -> Void)?
    /// Words so far (volatile), for display only.
    public var onPartial: ((String) -> Void)?
    public var onStopped: ((String?) -> Void)?

    private let engine = AVAudioEngine()
    private var task: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognizer: SFSpeechRecognizer?
    private let clock: () -> Double
    private var phraseStart: Double?
    private var lastText = ""
    private var settle: Timer?

    public init(clock: @escaping () -> Double) { self.clock = clock }

    /// Asks for speech permission. Only called from the presenter's own button.
    public static func requestPermission(_ done: @escaping @Sendable (SpeechAuthorization) -> Void) {
        SFSpeechRecognizer.requestAuthorization { _ in done(SystemSpeechEnvironment().authorization()) }
    }

    public func start(_ preflight: SpeechPreflight) throws {
        guard case .ready(let locale) = preflight, !listening else { return }
        guard let r = SFSpeechRecognizer(locale: Locale(identifier: locale)), r.supportsOnDeviceRecognition else {
            throw NSError(domain: "LocalListener", code: 1, userInfo: [NSLocalizedDescriptionKey: "On-device recognition isn’t available for \(locale)."])
        }
        recognizer = r
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.requiresOnDeviceRecognition = true      // never a server
        req.shouldReportPartialResults = true
        request = req
        let input = engine.inputNode
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { [weak req] buf, _ in req?.append(buf) }
        engine.prepare()
        try engine.start()
        listening = true
        task = r.recognitionTask(with: req) { [weak self] result, error in
            Task { @MainActor in self?.handle(result?.bestTranscription.formattedString, final: result?.isFinal ?? false, error: error) }
        }
    }

    private func handle(_ text: String?, final: Bool, error: Error?) {
        if let text, !text.isEmpty, text != lastText {
            if phraseStart == nil { phraseStart = clock() }
            lastText = text
            onPartial?(text)
            // Stable once nothing has changed for 0.6 s
            settle?.invalidate()
            settle = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in
                Task { @MainActor in self?.emit() }
            }
        }
        if final { emit() }
        if let error { stop(String(describing: error.localizedDescription)) }
    }

    private func emit() {
        settle?.invalidate()
        guard !lastText.isEmpty, let s = phraseStart else { return }
        onPhrase?(Utterance(text: lastText, start: s, end: clock()))
        // The next phrase starts fresh: restart the request so words don't accumulate
        phraseStart = nil
        lastText = ""
        restart()
    }

    private func restart() {
        guard listening, let r = recognizer else { return }
        task?.cancel()
        request?.endAudio()
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.requiresOnDeviceRecognition = true
        req.shouldReportPartialResults = true
        request = req
        engine.inputNode.removeTap(onBus: 0)
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: engine.inputNode.outputFormat(forBus: 0)) { [weak req] buf, _ in req?.append(buf) }
        task = r.recognitionTask(with: req) { [weak self] result, error in
            Task { @MainActor in self?.handle(result?.bestTranscription.formattedString, final: result?.isFinal ?? false, error: error) }
        }
    }

    public func stop(_ why: String? = nil) {
        guard listening else { return }
        listening = false
        settle?.invalidate()
        task?.cancel(); task = nil
        request?.endAudio(); request = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        onStopped?(why)
    }
}

import PassiveCore
