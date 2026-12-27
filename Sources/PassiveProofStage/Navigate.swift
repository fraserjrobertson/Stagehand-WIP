import AppKit
import PassiveAdapters
import PassiveCore
import PassiveStage
import SwiftUI
import UniformTypeIdentifiers

/// Taught navigation in one of the presenter's own windows. Off until turned on; predicts only until armed.
@MainActor
@Observable
final class NavModel {
    var enabled = false { didSet { session?.enabled = enabled; if !enabled { status = "Off." }; sync() } }
    var windows: [WindowChoice] = []
    /// Choosing another window after pinning un-pins: the session never stays bound to a window not shown here.
    var chosen: WindowChoice? { didSet { if chosen != pinnedChoice, session != nil { unpin("Window changed: press Pin again.") } } }
    private var pinnedChoice: WindowChoice?
    var busy = false
    var trusted: Bool?
    var observed: NavSnapshot?
    var status = "Off."
    var lessons: [NavLesson] = []
    var readiness: [String: String] = [:]
    var armed = false
    var rehearsed = false
    var log: [String] = []
    // Teaching
    var draftCues = ""
    var draftSteps: [NavStep] = []
    var picked: NavControl?
    var before: NavSnapshot?
    var checks: [NavStep.Check] = []

    private(set) var session: NavSession?
    private let started = Date()
    private var now: Double { Date().timeIntervalSince(started) }

    func showWindows() { trusted = WindowObserver.trusted; windows = WindowObserver.windows() }

    func unpin(_ why: String) {
        session?.stop()
        if let b = session?.book { lessons = b.lessons }
        session = nil; pinnedChoice = nil; observed = nil; readiness = [:]; armed = false; rehearsed = false; status = why
    }

    func pin() {
        guard let c = chosen else { return }
        start(NavSession(target: AXNavTarget(choice: c, clock: { [weak self] in self?.now ?? 0 }),
                         clock: { [weak self] in self?.now ?? 0 }, wait: { try? await Task.sleep(for: .seconds($0)) }))
        pinnedChoice = c
    }

    /// A made-up window inside this app (for checking these controls; nothing outside is touched).
    func useSynthetic() {
        let clock: () -> Double = { [weak self] in self?.now ?? 0 }
        start(NavSession(target: SyntheticNavTarget(clock: clock), clock: clock, wait: { try? await Task.sleep(for: .seconds($0)) }))
    }

    private func start(_ s: NavSession) {
        let carried = session?.book ?? NavLessonBook(lessons: lessons)
        s.enabled = enabled
        s.load(carried)
        session = s
        status = s.pin()
        observe()
        if s.pinned != nil { readiness = s.revalidate() }
        sync()
    }

    func observe() { observed = session?.target.snapshot(); if session?.pinned != nil, observed == nil { status = "Can’t observe that window now." } }

    // Teaching: the presenter picks a control, presses it themselves in their app, then captures the outcome.
    func pick(_ c: NavControl) { picked = c; before = session?.target.snapshot(); checks = []
        status = "Now press \(c.title) yourself in your app, then press Capture Outcome." }
    func capture() {
        guard let c = picked, let b = before, let a = session?.target.snapshot() else { status = "Can’t observe the window."; return }
        observed = a
        checks = NavSession.checks(for: c, before: b, after: a)
        status = checks.isEmpty ? "No visible change found. Pick another control, or try again." : "Choose how to check it worked."
    }
    func addStep(_ check: NavStep.Check) {
        guard let c = picked else { return }
        draftSteps.append(NavStep(control: c, check: check, source: c.needsReview ? observed?.pageURL : nil)); picked = nil; checks = []
    }
    // MARK: Simple teaching: record what the presenter clicks, then save

    var recording = false
    /// Other ways to prove each recorded step worked (the first is used).
    var stepChoices: [[NavStep.Check]] = []
    /// A change Stage saw but couldn't tie to a control: the presenter picks it.
    var unidentified: (before: NavSnapshot, after: NavSnapshot)?
    var tryResult = ""
    private var lastStable: NavSnapshot?
    private var lastStepAt = Date.distantPast

    // MARK: Saying a phrase into a box (one phrase, on this Mac only)
    enum DictationTarget { case cues, tryIt }
    var dictating: DictationTarget?
    var heard = ""
    var locale: () -> String = { Locale.current.identifier }
    var mainListening: () -> Bool = { false }
    private var dictation: LocalListener?
    private var dictationTimeout: Task<Void, Never>?

    func dictate(_ target: DictationTarget) {
        if dictating != nil { stopDictation(); return }
        guard !mainListening() else { status = "Stop Listening on the Stage tab first."; return }
        let pre = SpeechPreflight.check(locale: locale(), in: SystemSpeechEnvironment())
        guard case .ready = pre else { if case .unavailable(let why) = pre { status = why }; return }
        guard Permission.microphone.state == .allowed else { status = "Allow Microphone first, in the Permissions tab."; return }
        let l = LocalListener(clock: { [weak self] in self?.now ?? 0 })
        l.onPartial = { [weak self] in self?.heard = $0 }
        l.onPhrase = { [weak self] u in
            guard let self, let t = self.dictating else { return }
            let said = u.text.trimmingCharacters(in: .whitespacesAndNewlines)
            self.stopDictation()
            guard !said.isEmpty else { return }
            switch t {
            case .cues: self.draftCues = self.draftCues.trimmingCharacters(in: .whitespaces).isEmpty ? said : self.draftCues + ", " + said
            case .tryIt: self.tryOut(said)
            }
        }
        l.onStopped = { [weak self] why in self?.stopDictation(); if let why { self?.status = "Stopped listening: \(why)" } }
        do {
            try l.start(pre); dictation = l; dictating = target; heard = ""
            dictationTimeout = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(12))
                if !Task.isCancelled, self?.dictating != nil { self?.stopDictation(); self?.status = "Didn’t hear anything. Press the mic and try again." }
            }
        } catch { status = error.localizedDescription }
    }

    func stopDictation() { dictation?.stop(); dictation = nil; dictating = nil; heard = ""; dictationTimeout?.cancel() }
    private var recordTask: Task<Void, Never>?

    /// Chooses a window and pins it straight away.
    func choose(_ c: WindowChoice?) {
        chosen = c
        if c != nil { pin() }
    }

    func startRecording() {
        guard let s = session, s.pinned != nil else { status = "Choose your window first."; return }
        draftSteps = []; stepChoices = []; unidentified = nil
        lastStable = s.target.snapshot()
        guard lastStable != nil else { status = "Can’t see that window."; return }
        recording = true
        status = "Recording. Click through the steps in your window, one at a time."
        recordTask = Task { @MainActor [weak self] in
            var pending: NavSnapshot?
            while let self, self.recording, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400))
                guard self.recording, let now = self.session?.target.snapshot(), let base = self.lastStable else { continue }
                if now.state == base.state { pending = nil; continue }
                // Wait until the page settles (two looks the same) before noting the step
                if let p = pending, p.state == now.state {
                    var after = now
                    if after.focused == nil { after.focused = p.focused }
                    self.noteChange(before: base, after: after)
                    self.lastStable = now; pending = nil
                } else { pending = now }
            }
        }
    }

    func stopRecording() {
        recording = false; recordTask?.cancel(); recordTask = nil; unidentified = nil
        status = draftSteps.isEmpty ? "Nothing recorded." : "Recorded \(draftSteps.count) step(s). Check them, then press Save."
    }

    private func noteChange(before: NavSnapshot, after: NavSnapshot) {
        if let f = after.focused, before.controls.contains(where: { $0.same(as: f) }),
           !(draftSteps.last.map { $0.control.same(as: f) } ?? false && Date().timeIntervalSince(lastStepAt) < 4) { record(f, before, after) }
        // The page still settling after the last step (more of it loading): part of that step, not a new one
        else if Date().timeIntervalSince(lastStepAt) < 4 || after.focused.map({ f in draftSteps.last?.control.same(as: f) ?? false }) == true { return }
        else { unidentified = (before, after); status = "Something changed, but Stage couldn’t tell what you clicked. Pick it below." }
    }

    func pickUnidentified(_ c: NavControl) {
        guard let u = unidentified else { return }
        unidentified = nil
        record(c, u.before, u.after)
    }

    private func record(_ c: NavControl, _ before: NavSnapshot, _ after: NavSnapshot) {
        let choices = NavSession.checks(for: c, before: before, after: after)
        guard let first = choices.first else { status = "You clicked \(c.label), but nothing new appeared to check it by. Not recorded."; return }
        draftSteps.append(NavStep(control: c, check: first, source: c.needsReview ? before.pageURL : nil))
        stepChoices.append(choices)
        lastStepAt = Date()
        status = "Step \(draftSteps.count): \(c.label). Click the next one, or press Stop."
    }

    func setProof(_ i: Int, _ ch: NavStep.Check) { guard draftSteps.indices.contains(i) else { return }; draftSteps[i].check = ch }
    func dropStep(_ i: Int) { guard draftSteps.indices.contains(i) else { return }; draftSteps.remove(at: i); stepChoices.remove(at: i) }

    /// Saving is the presenter's say-so: the lesson is approved, and its steps reviewed as navigation only.
    func saveRecorded() {
        if recording { stopRecording() }
        let cues = draftCues.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let s = session, let p = s.pinned, !cues.isEmpty, !draftSteps.isEmpty else { status = "Type what you’ll say and record at least one step."; return }
        let l = NavLesson(cues: cues, steps: draftSteps, app: p.app)
        s.add(l)
        for (i, st) in l.steps.enumerated() where st.control.needsReview { s.review(l.id, step: i, true) }
        s.approve(l.id, true)
        readiness = s.revalidate()
        draftCues = ""; draftSteps = []; stepChoices = []
        status = "Saved “\(cues[0])”. Try it below."
        sync()
    }

    func tryOut(_ text: String) { guard let s = session else { return }; tryResult = s.rehearse(text); log.append("Try “\(text)”: \(tryResult)"); sync() }

    func review(_ id: String, step: Int, _ yes: Bool) { session?.review(id, step: step, yes); sync() }
    func noteManualChange() { session?.noteManualChange(); sync() }
    func finishLesson() {
        let cues = draftCues.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let s = session, let p = s.pinned, !cues.isEmpty, !draftSteps.isEmpty else { status = "A lesson needs a cue and at least one step."; return }
        s.add(NavLesson(cues: cues, steps: draftSteps, app: p.app))
        draftCues = ""; draftSteps = []; status = "Lesson added. Review and approve it below."
        sync()
    }

    func approve(_ id: String, _ yes: Bool) { session?.approve(id, yes); readiness = session?.revalidate() ?? [:]; sync() }
    func remove(_ id: String) { session?.remove(id); sync() }
    func revalidate() { readiness = session?.revalidate() ?? [:]; sync() }

    static var file: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("PassiveProof/Navigation/lessons.json") }
    func save() {
        guard let b = session?.book, !b.lessons.isEmpty else { return }
        do {
            try FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
            try e.encode(b).write(to: Self.file, options: .atomic)
            status = "Saved \(b.lessons.count) lesson(s) to \(Self.file.path)."
        } catch { status = "Couldn’t save: \(error.localizedDescription)" }
    }
    func loadSaved() {
        guard let d = try? Data(contentsOf: Self.file), let b = try? JSONDecoder().decode(NavLessonBook.self, from: d) else { status = "No saved lessons."; return }
        if let s = session { s.load(b); readiness = s.revalidate() } else { lessons = b.lessons }
        status = "Loaded \(b.lessons.count) lesson(s). They’re checked again in this window before use."
        sync()
    }

    func rehearse(_ text: String) { guard let s = session else { return }; log.append("Rehearse “\(text)”: " + s.rehearse(text)); sync() }
    func arm() { guard let s = session else { return }; log.append(s.arm()); sync() }
    func disarm() { session?.stop(); sync() }

    /// A phrase from the console (typed) or speech. Acts only when armed.
    func hear(_ text: String, typed: Bool) {
        guard enabled, let s = session else { return }
        let said = now
        switch s.hear(text) {
        case .narration(let n): log.append("“\(text)”: \(n)")
        case .hold(let h): log.append("“\(text)”: Pause: \(h)"); s.disarm(h)
        case .plan(_, let steps):
            if s.armed {
                busy = true
                Task { @MainActor in
                    let r = await s.perform(steps, saidAt: said, typedInConsole: typed)
                    log.append("“\(text)”: " + r); busy = s.busy; observe(); sync()
                }
            } else { log.append("“\(text)”: predicted only (not armed): " + steps.map(\.control.title).joined(separator: " → ")) }
        }
        observe(); sync()
    }

    func sync() {
        guard let s = session else { return }
        lessons = s.lessons; armed = s.armed; rehearsed = s.rehearsed; busy = s.busy
        let new = s.log.dropFirst(seenLog)
        log.append(contentsOf: new); seenLog = s.log.count
        if let latest = new.last { status = latest }
    }
    private var seenLog = 0
}

struct NavigateView: View {
    @Bindable var nav: NavModel
    @State private var tryText = ""
    @State private var sayText = ""

    var body: some View {
        Form {
            Section {
                Toggle("Let Stage move around my app", isOn: $nav.enabled)
                    .onChange(of: nav.enabled) { _, on in if on { nav.showWindows() } }
                Text("Show it once, then say the words and Stage clicks through for you. It only moves between screens: it never types, and never presses anything that sends, creates or changes data.")
                    .font(.caption).foregroundStyle(.secondary)
                if nav.armed {
                    HStack {
                        Label("LIVE: Stage will click when you say a cue", systemImage: "bolt.fill").foregroundStyle(.red).bold()
                        Spacer()
                        Button("Stop (Esc)") { nav.disarm() }.keyboardShortcut(.escape, modifiers: []).tint(.red)
                    }
                }
            }
            if nav.enabled {
                Section("1. Which window?") {
                    HStack {
                        Picker("Window", selection: Binding(get: { nav.chosen }, set: { nav.choose($0) })) {
                            Text("Choose…").tag(WindowChoice?.none)
                            ForEach(nav.windows) { w in Text("\(w.app) — \(w.title ?? "untitled")").tag(Optional(w)) }
                        }
                        Button("Refresh") { nav.showWindows() }
                    }
                    if nav.trusted == false { Text("Stage needs Accessibility: see the Permissions tab.").font(.caption).foregroundStyle(.orange) }
                    if let o = nav.observed {
                        Text(o.controls.isEmpty ? "Stage can’t see anything it could click in this window." : "Ready: Stage can see \(o.controls.count) thing(s) it could click.")
                            .font(.caption).foregroundStyle(o.controls.isEmpty ? .orange : .green)
                    }
                }
                if nav.session?.pinned != nil {
                    Section("2. Show it what to do") {
                        HStack {
                            TextField("What will you say? Type it, or press the mic and say it", text: $nav.draftCues)
                            micButton(.cues)
                        }
                        if nav.dictating == .cues { Text(nav.heard.isEmpty ? "Listening… say the phrase." : "Heard: \(nav.heard)").font(.caption).foregroundStyle(.blue) }
                        HStack {
                            if nav.recording {
                                Button { nav.stopRecording() } label: { Label("Stop", systemImage: "stop.fill") }.tint(.red)
                                Text("Now click through the steps in your window.").font(.caption)
                            } else {
                                Button { nav.startRecording() } label: { Label(nav.draftSteps.isEmpty ? "Record" : "Record again", systemImage: "record.circle") }
                            }
                        }
                        if let u = nav.unidentified {
                            Text("What did you just click?").font(.caption).bold()
                            ForEach(Array(u.before.controls.enumerated()), id: \.offset) { _, c in
                                Button(c.label) { nav.pickUnidentified(c) }.font(.caption)
                            }
                        }
                        ForEach(Array(nav.draftSteps.enumerated()), id: \.offset) { i, st in
                            HStack {
                                Text("\(i + 1). Click “\(st.control.label)”")
                                Spacer()
                                Menu("then check \(st.checkText)") {
                                    ForEach(Array((nav.stepChoices.indices.contains(i) ? nav.stepChoices[i] : []).enumerated()), id: \.offset) { _, ch in
                                        Button(NavStep(control: st.control, check: ch).checkText) { nav.setProof(i, ch) }
                                    }
                                }.font(.caption).fixedSize()
                                Button(role: .destructive) { nav.dropStep(i) } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
                            }
                        }
                        if !nav.draftSteps.isEmpty && !nav.recording {
                            Button("Save") { nav.saveRecorded() }
                            if nav.draftCues.trimmingCharacters(in: .whitespaces).isEmpty {
                                Text("Before saving, type or say what you’ll say, in the box at the top of this section.").font(.caption).foregroundStyle(.orange)
                            } else {
                                Text("Saving says these steps only move between screens.").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Text(nav.status).font(.caption)
                    }
                }
                if !nav.lessons.isEmpty {
                    Section("3. What it knows") {
                        ForEach(nav.lessons) { l in
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(l.cues.map { "“\($0)”" }.joined(separator: ", ")).bold()
                                    Text(l.steps.map { "“\($0.control.label)”" }.joined(separator: " → ")).font(.caption)
                                }
                                Spacer()
                                Text(nav.readiness[l.id] == "Ready" ? "Ready" : (nav.readiness[l.id] ?? "")).font(.caption)
                                    .foregroundStyle(nav.readiness[l.id] == "Ready" ? .green : .secondary)
                                Button("Remove") { nav.remove(l.id) }.buttonStyle(.borderless)
                            }
                        }
                        HStack { Button("Save on This Mac") { nav.save() }; Button("Load Saved") { nav.loadSaved() } }.font(.caption)
                    }
                    Section("4. Try it, then go live") {
                        HStack {
                            TextField("Type or say a phrase: shows what it would do, clicks nothing", text: $tryText).onSubmit { nav.tryOut(tryText); tryText = "" }
                            micButton(.tryIt)
                        }
                        if nav.dictating == .tryIt { Text(nav.heard.isEmpty ? "Listening… say the phrase." : "Heard: \(nav.heard)").font(.caption).foregroundStyle(.blue) }
                        if !nav.tryResult.isEmpty { Text(nav.tryResult).font(.caption) }
                        HStack {
                            if nav.armed { Button("Stop") { nav.disarm() }.tint(.red) }
                            else { Button("Go Live") { nav.arm() }.disabled(!nav.rehearsed) }
                            Text(nav.armed ? "Speech on the Stage tab, or typing below, now clicks in your window. Anything unexpected stops it." : "Try a phrase first.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if nav.armed { TextField("Say (typed)", text: $sayText).onSubmit { nav.hear(sayText, typed: true); sayText = "" } }
                    }
                }
                Section {
                    DisclosureGroup("More") {
                        Button("Practise on a Built-in Synthetic Window") { nav.useSynthetic() }
                        Button("Check Lessons Again Here") { nav.revalidate() }
                        Button("I Changed Something by Hand") { nav.noteManualChange() }
                        if let o = nav.observed {
                            Text("Things Stage can click: " + o.controls.map(\.label).joined(separator: ", ")).font(.caption)
                            if !o.ineligible.isEmpty {
                                Text("Left out: " + o.ineligible.map { "\($0.value) × \($0.key.rawValue)" }.sorted().joined(separator: "; ")).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Text("Log (private)").font(.caption).bold()
                        ForEach(Array(nav.log.suffix(14).reversed().enumerated()), id: \.offset) { _, l in Text(l).font(.caption) }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func micButton(_ t: NavModel.DictationTarget) -> some View {
        Button { nav.dictate(t) } label: {
            Image(systemName: nav.dictating == t ? "stop.circle.fill" : "mic.fill").foregroundStyle(nav.dictating == t ? .red : .accentColor)
        }
        .buttonStyle(.borderless)
        .help(nav.dictating == t ? "Stop listening" : "Say it instead of typing (this Mac only)")
    }
}
