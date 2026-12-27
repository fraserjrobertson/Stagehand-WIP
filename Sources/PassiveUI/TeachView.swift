import PassiveCore
import PassiveRehearsal
import SwiftUI

/// Teach small paths on a made-up app, name them in your own words, then ask for a new combination and
/// rehearse it step by step. No permissions; nothing outside this window is touched.
public struct TeachView: View {
    public init() {}
    @State private var world = BookingsWorld()
    @State private var teaching: TeachingRun?
    @State private var cue = ""
    @State private var book = SkillBook()
    @State private var dateText = ""
    @State private var request = ""
    @State private var pending: Ask?
    @State private var plan: [PlannedStep] = []
    @State private var next = 0
    @State private var status = ""
    @State private var confirmArmed = false

    public var body: some View {
        Form {
            Section {
                Text("1 · Teach: press Start Teaching, use the made-up app below, then name what you did in your own words. 2 · Ask for something new (another record, another date). 3 · Rehearse it one step at a time; it checks the app after every step and pauses when it should. Nothing outside this window is touched.")
                    .foregroundStyle(.secondary)
            }
            Section("Made-up app: bookings") {
                HStack {
                    ForEach(BookingsWorld.people, id: \.self) { p in
                        Button(p) { act(Act(.choose, p)) }.buttonStyle(.bordered)
                            .tint(world.selected == p ? .accentColor : .gray)
                    }
                }
                HStack {
                    Button("Details") { act(Act(.press, "Details")) }
                    TextField("Date (yyyy-MM-dd)", text: $dateText).frame(width: 140)
                    Button("Enter Date") { act(Act(.enter, "Date", value: dateText)) }.disabled(world.panel != "details")
                    Button("Book") { act(Act(.press, "Book")) }.disabled(world.panel != "details")
                    Button("Send (made-up)") { act(Act(.press, "Send")) }.disabled(world.panel != "details")
                }
                Text(world.facts.sorted { $0.key < $1.key }.map { "\($0.key) = \($0.value)" }.joined(separator: " · ").ifEmpty("Nothing selected."))
                    .font(.caption.monospaced())
                HStack {
                    Toggle("Fault: choosing slips to the next row", isOn: $world.slipsToNextRow)
                    Spacer()
                    Button("Reset App") { let f = world.slipsToNextRow; world = BookingsWorld(); world.slipsToNextRow = f }
                }
            }
            Section("Teach") {
                if let t = teaching {
                    Text("Teaching: \(t.evidence.count) interaction(s) seen.").bold()
                    TextField("What you'd say for this, e.g. “book a visit”", text: $cue)
                    HStack {
                        Button("Finish and Name It") { finish() }.disabled(cue.trimmingCharacters(in: .whitespaces).isEmpty || t.evidence.isEmpty)
                        Button("Cancel") { teaching = nil }
                    }
                } else {
                    HStack {
                        Button("Start Teaching") { teaching = TeachingRun(from: world); cue = "" }
                        Button("Use the Three Demo Lessons") { book.skills = TeachDemo.skills(); status = "Taught: open the details, book a visit, send it." }
                    }
                }
                ForEach(book.skills) { s in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("“\(s.cue)”").bold() + Text(s.effect == .none ? "" : "  — has an effect: always needs confirmation")
                        Text("Steps: " + s.steps.map { "\($0.kind.rawValue) \($0.target)\($0.value.map { " = \($0)" } ?? "")" }.joined(separator: " → ")).font(.caption)
                        Text("Needs: \(show(s.requires))   Brings about: \(show(s.provides))").font(.caption).foregroundStyle(.secondary)
                        Button("Forget") { book.skills.removeAll { $0.id == s.id } }.font(.caption)
                    }
                }
                HStack {
                    Button("Save Lessons on This Mac") { do { try book.save(); status = "Saved to \(SkillBook.file.path) (rehearsal only)." } catch { status = "Couldn’t save: \(error.localizedDescription)" } }
                        .disabled(book.skills.isEmpty)
                    Button("Load Saved Lessons") { book = SkillBook.load(); status = "Loaded \(book.skills.count) lesson(s)." }
                }
                Text("Lessons stay in rehearsal. They are never used as live rules.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Ask (type what you'd say)") {
                TextField("e.g. book Priya Shah for Friday — then “actually Monday”", text: $request).onSubmit { ask() }
                if let p = pending {
                    Text("Understood: record \(p.record ?? "—") · \(p.values.map { "\($0.key) \($0.value)" }.joined(separator: ", ").ifEmpty("no values"))"
                         + (p.excluded.isEmpty ? "" : " · ruled out: \(p.excluded.compactMap { id in book.skills.first { $0.id == id }?.cue }.joined(separator: ", "))"))
                        .font(.caption)
                }
                ForEach(Array(plan.enumerated()), id: \.offset) { i, s in
                    Text("\(i < next ? "✓" : i == next ? "▸" : " ") \(i + 1). \(s.act.kind.rawValue) \(s.act.target)\(s.act.value.map { " = \($0)" } ?? "")  (\(s.skill))\(s.needsConfirmation ? " — needs confirmation" : "")")
                        .font(.body.monospaced())
                }
                if !plan.isEmpty {
                    HStack {
                        Button(next < plan.count ? "Rehearse Next Step" : "Done") { step(confirmed: false) }.disabled(next >= plan.count)
                        if confirmArmed { Button("Confirm This Protected Step") { step(confirmed: true) } }
                    }
                }
                if !status.isEmpty { Text(status) }
            }
        }
        .formStyle(.grouped)
    }

    private func show(_ f: Facts) -> String { f.isEmpty ? "—" : f.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ", ") }

    private func act(_ a: Act) {
        if teaching != nil { teaching!.act(a); world = teaching!.world } else { world.perform(a) }
    }

    private func finish() {
        guard let t = teaching, let s = t.learn(cue: cue.trimmingCharacters(in: .whitespaces)) else { return }
        book.skills.append(s); teaching = nil
        status = "Learned “\(s.cue)” from \(t.evidence.count) interaction(s)."
    }

    private func ask() {
        let text = request.trimmingCharacters(in: .whitespaces); request = ""
        guard !text.isEmpty else { return }
        let c = Asking.correct(text, pending: pending, skills: book.skills, records: BookingsWorld.people)
        if c.isCorrection, c.ask == nil { status = "Pause: that sounds like a correction, but there’s nothing to correct."; return }
        let a = c.ask ?? Asking.read(text, skills: book.skills, records: BookingsWorld.people)
        pending = a; next = 0; confirmArmed = false
        switch Planner.plan(a, skills: book.skills, now: world.facts) {
        case .hold(let why): plan = []; status = "Pause: \(why)"
        case .steps(let s, let notes): plan = s; status = (c.isCorrection ? "Corrected. " : "") + "Plan of \(s.count) step(s), composed from \(Set(s.map(\.skill)).count) lesson(s). " + notes.joined(separator: " ")
        }
    }

    private func step(confirmed: Bool) {
        guard next < plan.count else { return }
        switch Rehearser.step(plan[next], in: &world, confirmed: confirmed) {
        case .done: next += 1; confirmArmed = false; status = next == plan.count ? "Rehearsed all steps; the app shows what was expected." : "Step \(next) checked."
        case .paused(let why): confirmArmed = true; status = "Pause: \(why)"
        case .mismatch(let why): confirmArmed = false; status = "Pause: \(why)"; plan = Array(plan.prefix(next))
        }
    }
}

extension String { func ifEmpty(_ s: String) -> String { isEmpty ? s : self } }
