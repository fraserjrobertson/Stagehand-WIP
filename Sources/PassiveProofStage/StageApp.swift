import AppKit
import PassiveCore
import PassiveStage
import PassiveUI
import SwiftUI

@main
struct StageApp: App {
    @State private var model = StageModel()
    init() { NSApplication.shared.setActivationPolicy(.regular) }
    var body: some Scene {
        WindowGroup("Presenter Console", id: "console") {
            ConsoleRoot(model: model).frame(minWidth: 460, minHeight: 600)
        }
        .defaultSize(width: 520, height: 760)
        .defaultPosition(.leading)
        Window("Sample Records — Audience", id: "audience") {
            AudienceView(model: model).frame(minWidth: 620, minHeight: 440)
        }
        .defaultSize(width: 820, height: 560)
        .defaultPosition(.trailing)
    }
}

// MARK: - Audience: only the sample app. No transcript, no diagnostics.

struct AudienceView: View {
    let model: StageModel
    var body: some View {
        if let w = model.world {
            NavigationSplitView {
                List(w.pack.sample.records, id: \.name, selection: Binding(get: { w.selected }, set: { if let n = $0, n != w.selected { model.manual(Act(.choose, n)) } })) { r in
                    Label(r.name, systemImage: "person.crop.circle").tag(r.name)
                }
                .navigationTitle(w.pack.sample.title)
            } detail: {
                if let r = w.record { RecordView(model: model, world: w, record: r) }
                else { ContentUnavailableView("Choose a record", systemImage: "person.2") }
            }
            .animation(.easeInOut(duration: 0.25), value: w)
        } else {
            ContentUnavailableView("Waiting to start", systemImage: "rectangle.on.rectangle")
        }
    }
}

struct RecordView: View {
    let model: StageModel
    let world: SampleWorld
    let record: StagePack.Record
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(record.name).font(.largeTitle.bold())
            Picker("", selection: Binding(get: { world.tab ?? "" }, set: { model.manual(Act(.press, $0)) })) {
                ForEach(world.pack.sample.tabs, id: \.self) { Text($0).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            Group {
                switch world.tab {
                case "History":
                    List(record.history, id: \.self) { Label($0, systemImage: "clock") }
                default:
                    Form {
                        if let fields = world.pack.sample.fields[world.tab ?? ""] {
                            ForEach(fields, id: \.self) { f in LabeledContent(f, value: world.form[f] ?? "—") }
                        } else if world.tab == world.pack.sample.tabs.first {
                            ForEach(record.details.sorted { $0.key < $1.key }, id: \.key) { LabeledContent($0.key, value: $0.value) }
                        }
                        let buttons = world.pack.sample.buttons.filter { $0.tab == world.tab }
                        if !buttons.isEmpty {
                            HStack {
                                ForEach(buttons, id: \.label) { b in
                                    Button(b.label) { model.manual(Act(.press, b.label)) }
                                        .disabled(b.effect != "none")
                                        .help(b.effect != "none" ? "Not available in this sample" : "")
                                }
                            }
                        }
                        if let p = world.shown["preview"], world.tab == "Letter" || world.pack.sample.buttons.contains(where: { $0.tab == world.tab && $0.sets["preview"] != nil }) {
                            GroupBox("Preview") {
                                Text("Dear \(p),\n\nThis is a sample letter about your record. Nothing has been sent.")
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                            }
                        }
                    }
                    .formStyle(.grouped)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(24)
    }
}

// MARK: - Presenter console

struct ConsoleRoot: View {
    let model: StageModel
    @AppStorage("stage.walkthroughSeen") private var seen = false
    @State private var showWalkthrough = false
    @Environment(\.openWindow) private var openWindow
    private let smoke = ProcessInfo.processInfo.arguments.firstIndex(of: "--smoke-test")
    private let navSmoke = ProcessInfo.processInfo.arguments.firstIndex(of: "--smoke-navigate")
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            ConsoleView(model: model, help: { showWalkthrough = true }).tabItem { Text("Stage") }.tag(0)
            NavigateView(nav: model.nav).tabItem { Text("Navigate (opt-in)") }.tag(1)
            LiveView().tabItem { Text("Watch (read-only)") }.tag(2)
            PermissionsView(askFirstOnAppear: false).tabItem { Text("Permissions") }.tag(3)
        }
        .sheet(isPresented: $showWalkthrough) { Walkthrough { seen = true; showWalkthrough = false } }
        .onAppear {
            openWindow(id: "audience")
            if let i = smoke { Smoke.run(model: model, out: ProcessInfo.processInfo.arguments.dropFirst(i + 1).first) }
            else if let i = navSmoke { tab = 1; Smoke.navigate(model: model, out: ProcessInfo.processInfo.arguments.dropFirst(i + 1).first) }
            else if !seen { showWalkthrough = true }
        }
    }
}

struct ConsoleView: View {
    @Bindable var model: StageModel
    let help: () -> Void
    @State private var typed = ""
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Form {
            Section {
                HStack {
                    Text(model.packStatus).foregroundStyle(model.director == nil ? .red : .secondary)
                    Spacer()
                    Button("Load Pack…") { model.loadPack() }
                    Button("Show Audience") { openWindow(id: "audience") }
                    Button { help() } label: { Image(systemName: "questionmark.circle") }.buttonStyle(.borderless)
                }
            }
            Section("Run-through (no microphone needed)") {
                ForEach(Array(model.script.enumerated()), id: \.offset) { i, l in
                    HStack {
                        Image(systemName: i < model.line ? "checkmark.circle.fill" : i == model.line ? "arrowtriangle.right.circle.fill" : "circle")
                            .foregroundStyle(i == model.line ? Color.accentColor : .secondary)
                        Text("“\(l.say)”")
                        Spacer()
                        Text(l.note).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Button(model.line < model.script.count ? "Say Next Line" : "Run-through finished") { model.nextLine() }
                    .keyboardShortcut(.return, modifiers: [.command])
                    .disabled(model.line >= model.script.count || model.director == nil || model.nav.enabled)
                if model.nav.enabled {
                    HStack {
                        Text(model.nav.armed ? "ARMED: cues switch tabs in your window, not this sample." : "Navigation mode is on: cues go to your window (predict only), not this sample.")
                            .font(.caption).foregroundStyle(model.nav.armed ? .red : .orange)
                        if model.nav.armed { Button("Stop") { model.nav.disarm() } }
                    }
                }
            }
            Section("Say it yourself") {
                TextField("Type exactly what you’d say, then Return", text: $typed)
                    .onSubmit { model.say(typed); typed = "" }
                HStack {
                    if model.listener == nil {
                        Button("Start Listening") { model.startListening() }
                    } else {
                        Button("Stop Listening") { model.stopListening() }.tint(.red)
                    }
                    Text(model.listener != nil ? "Listening on this Mac only" : speechNote).font(.caption).foregroundStyle(.secondary)
                }
                if !model.partial.isEmpty { Text(model.partial).italic().foregroundStyle(.secondary) }
            }
            Section("Control") {
                HStack {
                    Button(model.paused ? "Resume" : "Pause") { model.togglePause() }
                    Button("Back") { model.back() }.disabled(model.director?.canGoBack != true)
                    Button("Reset") { model.reset() }
                    Spacer()
                    Toggle("I’ll take over", isOn: Binding(get: { model.takenOver }, set: { _ in model.toggleTakeOver() }))
                }
                if model.queued > 0 { Text("\(model.queued) step(s) to play").font(.caption) }
                Text("You can click in the audience window at any time; anything queued is dropped.").font(.caption).foregroundStyle(.secondary)
            }
            Section("What it heard and did (private)") {
                ForEach(Array(model.log.suffix(12).reversed().enumerated()), id: \.offset) { _, e in
                    VStack(alignment: .leading, spacing: 2) {
                        if !e.said.isEmpty { Text("“\(e.said)”").bold() }
                        Text(e.decision).foregroundStyle(e.decision.hasPrefix("Pause") || e.decision.hasPrefix("Stopped") ? .orange : .primary)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var speechNote: String {
        switch model.speech {
        case .unavailable(let why)?: return why
        default: return "Off. Speech stays on this Mac."
        }
    }
}

struct Walkthrough: View {
    let done: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Welcome to StageHand").font(.title2.bold())
            Label("The Audience window is a made-up sample app. Share only that window; it never shows what you type or what it heard.", systemImage: "rectangle.on.rectangle")
            Label("Press Say Next Line to rehearse. No microphone or permission is needed.", systemImage: "text.bubble")
            Label("Or type, or press Start Listening, and say the same things. Both take exactly the same path.", systemImage: "mic")
            Label("Pause, Back, Reset and I’ll take over are always there. Clicking in the sample also takes over.", systemImage: "hand.raised")
            Label("Anything that would send, book or publish stops at the preview. Nothing leaves the sample.", systemImage: "lock")
            HStack { Spacer(); Button("Start") { done() }.keyboardShortcut(.defaultAction) }
        }
        .padding(24).frame(width: 480)
    }
}

// MARK: - Smoke check: synthetic script through the real windows, results to a file, then quit

@MainActor
enum Smoke {
    /// The Navigate tab, driven through its own model against the built-in synthetic window only.
    /// Touches no other app, no microphone, no permissions, and saves nothing.
    @MainActor static func navigate(model: StageModel, out: String?) {
        Task { @MainActor in
            let nav = model.nav
            func settle(_ s: Double = 0.4) async { try? await Task.sleep(for: .seconds(s)) }
            var steps: [[String: String]] = []
            @MainActor func note(_ what: String) { steps.append(["step": what, "status": nav.status, "armed": "\(nav.armed)", "log": nav.log.last ?? ""]) }
            await settle(1)
            let sampleBefore = model.world?.facts ?? [:]
            model.say("let's look at Alex Chen")                    // mode off: goes to the sample only
            await settle(2)
            let sampleAfterOff = model.world?.facts ?? [:]
            nav.enabled = true; note("enabled")
            nav.useSynthetic(); note("pinned synthetic")
            let synth = nav.session?.target as? SyntheticNavTarget
            guard let history = nav.observed?.controls.first(where: { $0.label == "History" }) else { return finish(out, ["error": "no History"]) }
            nav.pick(history); note("picked History")
            synth?.selected = "History"                             // the presenter's own press, in the made-up window
            nav.capture(); note("captured: \(nav.checks.count) checks")
            nav.addStep(.selected)
            nav.draftCues = "here's their history, past activity"
            nav.finishLesson(); note("lesson added")
            synth?.selected = "Overview"
            if let id = nav.lessons.first?.id { nav.approve(id, true) }; note("approved: \(nav.readiness.values.sorted())")
            nav.rehearse("here's their history"); note("rehearsed")
            nav.arm(); note("armed")
            model.say("here's their history")                      // mode on: goes to navigation only
            await settle(0.8); note("performed")
            let facts = model.world?.facts ?? [:]
            await settle(0.4)
            let png = shot(titleSuffix: "Presenter Console", out.map { $0 + ".navigate.png" })
            nav.disarm(); note("disarmed")
            let off = { nav.enabled = false }; off()
            finish(out, ["steps": steps, "syntheticSelected": synth?.selected ?? "", "sampleUnchangedWhileNavOn": facts == sampleAfterOff,
                         "sampleChangedWhileNavOff": sampleAfterOff != sampleBefore, "finalArmed": nav.armed, "finalEnabled": nav.enabled,
                         "listening": model.listener != nil, "consolePNG": png])
        }
    }
    @MainActor static func shot(titleSuffix: String, _ path: String?) -> Bool {
        guard let path, let w = NSApp.windows.first(where: { $0.title.hasSuffix(titleSuffix) }), let v = w.contentView,
              let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return false }
        v.cacheDisplay(in: v.bounds, to: rep)
        return (try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))) != nil
    }
    @MainActor static func finish(_ out: String?, _ report: [String: Any]) {
        if let out, let d = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: URL(fileURLWithPath: out)) }
        NSApp.terminate(nil)
    }
    static func run(model: StageModel, out: String?) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            var results: [[String: String]] = []
            if let d = model.director {
                for l in model.script {
                    let decision = d.hear(l.say)
                    let steps = d.runAll()
                    model.sync()
                    results.append(["said": l.say, "decision": decision, "steps": steps.map { "\($0)" }.joined(separator: " | ")])
                }
            }
            try? await Task.sleep(for: .seconds(1))
            let windows = NSApp.windows.filter { $0.isVisible }.map { $0.title }
            let report: [String: Any] = ["visibleWindows": windows, "facts": model.world?.facts ?? [:],
                                         "refused": model.world?.refused ?? [], "lines": results, "pack": model.packStatus,
                                         "navigationEnabled": model.nav.enabled, "navigationArmed": model.nav.armed]
            if let out, let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: out))
            }
            // A picture of the audience window's own content (this app's window only)
            if let out, let w = NSApp.windows.first(where: { $0.title.hasSuffix("Audience") }), let v = w.contentView,
               let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out + ".audience.png"))
            }
            NSApp.terminate(nil)
        }
    }
}
