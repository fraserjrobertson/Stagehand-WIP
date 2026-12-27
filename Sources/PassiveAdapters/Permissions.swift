import ApplicationServices
import AVFoundation
import Foundation
import Speech

/// The three permissions StageHand can use, each read without prompting and requested only when the
/// presenter presses its button. Asking only shows macOS's own prompt; the presenter decides there.
public enum Permission: String, CaseIterable, Sendable, Identifiable {
    case accessibility = "Accessibility", microphone = "Microphone", speech = "Speech Recognition"
    public var id: String { rawValue }

    public enum State: String, Sendable { case allowed = "Allowed", notAsked = "Not asked yet", denied = "Denied or restricted" }

    public var purpose: String {
        switch self {
        case .accessibility: return "Read (never control) the one window you choose."
        case .microphone: return "Hear you, only after you press Start Listening. No audio is kept."
        case .speech: return "Turn speech into words on this Mac only."
        }
    }

    public var state: State {
        switch self {
        case .accessibility:
            // macOS can't tell "not asked" from "denied" here: both are not yet allowed
            return AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: false] as CFDictionary) ? .allowed : .notAsked
        case .microphone:
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: return .allowed
            case .notDetermined: return .notAsked
            default: return .denied
            }
        case .speech:
            switch SFSpeechRecognizer.authorizationStatus() {
            case .authorized: return .allowed
            case .notDetermined: return .notAsked
            default: return .denied
            }
        }
    }

    /// Shows macOS's own prompt for this permission. Records nothing and changes no setting itself.
    public func request(_ done: @escaping @Sendable () -> Void) {
        switch self {
        case .accessibility:
            _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
            done()
        case .microphone: AVCaptureDevice.requestAccess(for: .audio) { _ in done() }
        case .speech: SFSpeechRecognizer.requestAuthorization { _ in done() }
        }
    }

    /// The first one not yet allowed, in the order the presenter will meet them.
    public static var firstOutstanding: Permission? { allCases.first { $0.state != .allowed } }
}
