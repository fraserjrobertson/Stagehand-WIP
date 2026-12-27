import AppKit
import PassiveAdapters
import PassiveCore
import PassiveRehearsal
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Rehearsal: no permissions, synthetic screen, typed speech

public struct RehearsalView: View {
    public init() {}
    @State private var screen = RehearsalScreen()
    @State private var words = ""
    @State private var results: [(said: String, got: String, expect: String?)] = []
    private let started = Date()

    public var body: some View {
        Form {
            Section {
                Text("Nothing here needs a microphone, another app or any permission. The screen is made up; type what you'd say, and see what StageHand would do next. It never does it.")
                    .foregroundStyle(.secondary)
            }
            Section("Try one") {
                ForEach(Array(RehearsalScreen.examples.enumerated()), id: \.offset) { _, e in
                    Button { screen = e.screen; run(e.say, expect: e.expect) } label: {
                        HStack { Text(e.title); Spacer(); Text("“\(e.say)”").foregroundStyle(.secondary).lineLimit(1) }
                    }
                    .buttonStyle(.plain)
                }
            }
            Section("Or set up the screen yourself") {
                Picker("Selected", selection: $screen.selected) {
                    Text("None").tag(Int?.none)
                    ForEach(screen.records.indices, id: \.self) { Text(screen.records[$0]).tag(Optional($0)) }
                }
                Picker("Pointer over", selection: $screen.hovered) {
                    Text("Nothing").tag(Int?.none)
                    ForEach(screen.records.indices, id: \.self) { Text(screen.records[$0]).tag(Optional($0)) }
                }
                Toggle("History button in every row", isOn: $screen.rowButtons)
                Toggle("Two History buttons in the selected row", isOn: $screen.duplicateInRow)
                Toggle("Chosen window is in front", isOn: $screen.frontmost)
                Toggle("Observing a lookalike window instead", isOn: $screen.lookalike)
                Toggle("Changed something by hand since", isOn: $screen.manualChange)
                Toggle("Selection can't be seen", isOn: $screen.hideSelection)
                Stepper(String(format: "Observation age: %.1f s", screen.age), value: $screen.age, in: 0...10, step: 0.5)
            }
            Section("Say (type)") {
                TextField("e.g. show Priya Shah's history", text: $words).onSubmit { run(words, expect: nil); words = "" }
            }
            Section("What it would do next (private)") {
                ForEach(Array(results.prefix(25).enumerated()), id: \.offset) { _, r in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("“\(r.said)”").bold()
                        Text(r.got)
                        if let e = r.expect { Text("Expected: \(e)").font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func run(_ said: String, expect: String?) {
        let t = Date().timeIntervalSince(started) + 10
        let p = screen.predict(said, at: t)
        results.insert((said, describe(p) + (p.notes.isEmpty ? "" : " — " + p.notes.joined(separator: " ")), expect), at: 0)
    }
}

// MARK: - Live: each part is off until you turn it on

@MainActor
@Observable
final class Live {
    let started = Date()
    var now: Double { Date().timeIntervalSince(started) }

    var locale = Locale.current.identifier
    var preflight: SpeechPreflight?
    var partial = ""
    var listener: LocalListener?

    var windows: [WindowChoice] = []
    var chosen: WindowChoice?
    var observeStatus = "No window chosen."
    var trusted: Bool?

    var pack: Pack?
    var packName = "No pack loaded."
    var hints: [Hint] = []
    var hintSource = ""
    var typed = ""
    var session = Session()
    var history: [(said: String, got: String, age: String)] = []

    func checkSpeech() { preflight = SpeechPreflight.check(locale: locale, in: SystemSpeechEnvironment()) }
    func allowSpeech() { LocalListener.requestPermission { _ in Task { @MainActor in self.checkSpeech() } } }

    func startListening() {
        checkSpeech()
        guard let ready = preflight, case .ready = ready else { return }
        let l = LocalListener(clock: { [weak self] in self?.now ?? 0 })
        l.onPartial = { [weak self] in self?.partial = $0 }
        l.onPhrase = { [weak self] in self?.consider($0) }
        l.onStopped = { [weak self] why in self?.listener = nil; if let why { self?.preflight = .unavailable("Stopped: \(why)") } }
        do { try l.start(ready); listener = l } catch { preflight = .unavailable(error.localizedDescription) }
    }
    func stopListening() { listener?.stop(); listener = nil; partial = "" }

    func showWindows() { trusted = WindowObserver.trusted; windows = WindowObserver.windows() }

    func loadPack() {
        guard let url = pick(), let data = try? Data(contentsOf: url), let p = try? JSONDecoder().decode(Pack.self, from: data) else { return }
        pack = p
        packName = "\(p.name): \(p.capabilities.count) capabilities"
    }

    /// Imports a COPY of an older pack, read as hints only. The original file isn't changed.
    func importLegacy() {
        guard let url = pick(), let data = try? Data(contentsOf: url) else { return }
        do {
            let (name, hints) = try LegacyHints.parse(data)
            let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("PassiveProof/Imported", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try data.write(to: dir.appendingPathComponent("\(Int(Date().timeIntervalSince1970))-\(url.lastPathComponent)"))
            self.hints = hints
            hintSource = "\(name): \(hints.count) hints, copied for review. Nothing in it is trusted."
        } catch {
            hintSource = "That file isn’t a pack this can read."
        }
    }

    /// Adds a reviewed hint as a capability, with an unknown effect (so it always needs confirmation).
    func adopt(_ h: Hint, control: String) {
        var p = pack ?? Pack(name: "Reviewed hints", capabilities: [])
        p.capabilities.append(h.capability(control: control, scope: "record"))
        pack = p
        packName = "\(p.name): \(p.capabilities.count) capabilities"
    }

    private func pick() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        return panel.runModal() == .OK ? panel.url : nil
    }

    func submitTyped() {
        let t = typed.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        let n = now
        consider(Utterance(text: t, start: n, end: n), typed: true)
        typed = ""
    }

    /// A phrase heard or typed: observe the chosen window now, then predict privately.
    func consider(_ u: Utterance, typed: Bool = false) {
        let version = session.newRequest()
        var obs: Snapshot?
        if let c = chosen {
            switch WindowObserver.observe(c, at: now, typedInConsole: typed) {
            case .success(let o):
                if session.accept(o, forVersion: version) { obs = o }
                observeStatus = "Observed \(o.elements.count) elements."
            case .failure(let f): observeStatus = "Can’t observe: \(f)."
            }
        }
        let chosenSurface = chosen.flatMap { c in obs.map { SurfaceID(app: $0.surface.app, pid: c.pid, window: c.title ?? $0.surface.window) } }
        let p = Predictor().predict(.init(chosen: chosenSurface, observation: obs, utterance: u, manualChangeAt: session.manualChangeAt,
                                          pack: pack ?? Pack(name: "none", capabilities: []), now: now))
        history.insert((u.text, describe(p) + " — " + p.notes.joined(separator: " "),
                        obs.map { String(format: "observation age %.2fs", u.end - $0.capturedAt) } ?? "no observation"), at: 0)
    }

    func noteManualChange() { session.noteManualChange(at: now) }
}

public struct LiveView: View {
    public init() {}
    @State private var live = Live()
    @State private var controlFor: [String: String] = [:]

    public var body: some View {
        Form {
            Section {
                Text("Each part below stays off until you turn it on. StageHand only watches and suggests; it never clicks or types in another app.")
                    .foregroundStyle(.secondary)
            }
            Section("1. Speech, on this Mac only (optional)") {
                TextField("Language", text: $live.locale)
                if let p = live.preflight {
                    switch p {
                    case .ready(let l): Label("Ready: \(l), recognised on this Mac", systemImage: "checkmark.circle")
                    case .unavailable(let why): Label(why, systemImage: "mic.slash")
                    }
                }
                HStack {
                    Button("Check Speech") { live.checkSpeech() }
                    Button("Allow Speech Recognition…") { live.allowSpeech() }
                    Spacer()
                    if live.listener == nil {
                        Button("Start Listening") { live.startListening() }
                            .disabled({ if let p = live.preflight, case .ready = p { return false }; return true }())
                    } else {
                        Button("Stop Listening") { live.stopListening() }
                    }
                }
                if !live.partial.isEmpty { Text(live.partial).foregroundStyle(.secondary) }
            }
            Section("2. A window to watch (read-only)") {
                Button("Show Windows") { live.showWindows() }
                if live.trusted == false {
                    Text("To watch another app, allow StageHand in System Settings › Privacy & Security › Accessibility. It never asks for you.")
                        .foregroundStyle(.secondary)
                }
                if !live.windows.isEmpty {
                    Picker("Window", selection: $live.chosen) {
                        Text("None").tag(WindowChoice?.none)
                        ForEach(live.windows) { w in Text("\(w.app) — \(w.title ?? "untitled")").tag(Optional(w)) }
                    }
                }
                Button("I Changed Something by Hand") { live.noteManualChange() }
                Text(live.observeStatus).foregroundStyle(.secondary)
            }
            Section("3. What it knows") {
                Text(live.packName)
                HStack { Button("Load Pack…") { live.loadPack() }; Button("Import Older Pack as Hints…") { live.importLegacy() } }
                if !live.hintSource.isEmpty { Text(live.hintSource).foregroundStyle(.secondary) }
                ForEach(live.hints) { h in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(h.name).bold()
                        if !h.cues.isEmpty { Text("Words: " + h.cues.joined(separator: " · ")).font(.caption) }
                        Text(h.notes.joined(separator: "; ")).font(.caption).foregroundStyle(.secondary)
                        if !h.candidateControls.isEmpty {
                            HStack {
                                Picker("Control", selection: Binding(get: { controlFor[h.id] ?? "" }, set: { controlFor[h.id] = $0 })) {
                                    Text("Choose…").tag("")
                                    ForEach(h.candidateControls, id: \.self) { Text($0).tag($0) }
                                }
                                Button("Use (needs confirmation)") { if let c = controlFor[h.id], !c.isEmpty { live.adopt(h, control: c) } }
                                    .disabled((controlFor[h.id] ?? "").isEmpty)
                            }
                        }
                    }
                }
            }
            Section("Type instead of speaking") {
                TextField("e.g. show the selected record’s history", text: $live.typed).onSubmit { live.submitTyped() }
            }
            Section("What it would do next (private; nothing is done)") {
                ForEach(Array(live.history.prefix(20).enumerated()), id: \.offset) { _, h in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("“\(h.said)”").bold()
                        Text(h.got)
                        Text(h.age).font(.caption).foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
