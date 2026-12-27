import AppKit
import Foundation
import PassiveAdapters
import PassiveCore
import PassiveStage
import UniformTypeIdentifiers

/// Holds the director and mirrors its state for the two windows. Spoken and typed cues take the same path.
@MainActor
@Observable
final class StageModel {
    private(set) var director: StageDirector?
    var world: SampleWorld?
    var log: [StageDirector.Entry] = []
    var queued = 0
    var paused = false
    var takenOver = false
    var packStatus = "No pack loaded. Load one to start."
    var script: [StagePack.Line] = []
    var line = 0
    var stepGap: Double = 0.7
    /// Taught navigation in the presenter's own window (off by default). When on, cues go there instead.
    let nav = NavModel()

    // Speech: local only, started and stopped by the presenter
    var locale = Locale.current.identifier
    var speech: SpeechPreflight?
    var listener: LocalListener?
    var partial = ""
    private let started = Date()
    private var pumping = false

    init(loadSample: Bool = true) {
        // In the .app the sample sits in Contents/Resources; when run from the build folder, in the module bundle
        let url = Bundle.main.url(forResource: "sample-records", withExtension: "json")
            ?? Bundle.module.url(forResource: "sample-records", withExtension: "json")
        if loadSample, let url, let d = try? Data(contentsOf: url) { load(d) }
        nav.locale = { [unowned self] in locale }
        nav.mainListening = { [unowned self] in listener != nil }
    }

    func load(_ data: Data) {
        guard let p = try? StagePack.load(data) else { packStatus = "That file isn’t a stage pack."; return }
        let d = StageDirector(pack: p)
        director = d; script = p.script; line = 0
        packStatus = "\(p.name): \(p.sample.records.count) records, \(d.skills.count) cues"
        sync()
    }

    func loadPack() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let u = panel.url, let d = try? Data(contentsOf: u) else { return }
        load(d)
    }

    /// A phrase, typed or heard. Plans now; steps then play on the audience window one at a time.
    /// Typed and spoken cues go to exactly one place (see CueRouter).
    var router: CueRouter {
        CueRouter(navigationOn: { [unowned self] in nav.enabled }, toSample: { [unowned self] in sample($0) },
                  toNavigate: { [unowned self] in nav.hear($0, typed: $1) })
    }
    func say(_ text: String, typed: Bool = true) { router.send(text, typed: typed) }

    private func sample(_ text: String) {
        guard let d = director else { log.append(.init(said: text, decision: "No pack loaded: nothing to drive.")); return }
        d.hear(text); sync(); pump()
    }

    func nextLine() { guard !nav.enabled, line < script.count else { return }; say(script[line].say); line += 1 }

    private func pump() {
        guard !pumping else { return }
        pumping = true
        Task { @MainActor in
            defer { pumping = false }
            while let d = director, d.queue.count > 0, !d.paused, !d.takenOver {
                try? await Task.sleep(for: .seconds(stepGap))
                if d.step() == .idle { break }
                sync()
            }
        }
    }

    func togglePause() { director?.paused.toggle(); sync(); pump() }
    func toggleTakeOver() { director?.takenOver.toggle(); sync() }
    func back() { director?.back(); line = max(0, line - 1); sync() }
    func reset() { director?.reset(); line = 0; sync() }
    func manual(_ a: Act) { director?.manual(a); sync() }

    func sync() {
        guard let d = director else { return }
        world = d.world; log = d.log; queued = d.queue.count; paused = d.paused; takenOver = d.takenOver
    }

    // MARK: Speech
    func checkSpeech() { speech = SpeechPreflight.check(locale: locale, in: SystemSpeechEnvironment()) }
    func startListening() {
        checkSpeech()
        guard let ready = speech, case .ready = ready else { return }
        // Never let starting the microphone raise macOS's prompt: that's asked only from the Permissions tab
        guard Permission.microphone.state == .allowed else { speech = .unavailable("Allow Microphone first, in the Permissions tab."); return }
        let l = LocalListener(clock: { [weak self] in self.map { Date().timeIntervalSince($0.started) } ?? 0 })
        l.onPartial = { [weak self] in self?.partial = $0 }
        l.onPhrase = { [weak self] u in self?.partial = ""; self?.say(u.text, typed: false) }
        l.onStopped = { [weak self] why in self?.listener = nil; if let why { self?.speech = .unavailable("Stopped: \(why)") } }
        do { try l.start(ready); listener = l } catch { speech = .unavailable(error.localizedDescription) }
    }
    func stopListening() { listener?.stop(); listener = nil; partial = ""; nav.disarm() }
}
