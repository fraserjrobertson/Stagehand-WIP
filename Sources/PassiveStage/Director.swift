import Foundation
import PassiveCore

/// Turns narration (spoken or typed, the same path) into steps on the isolated sample, one at a time, with
/// every step checked against the sample's own state. Never carries out a protected step: it stops there.
public final class StageDirector {
    public struct Entry: Equatable, Sendable { public var said: String; public var decision: String; public init(said: String, decision: String) { self.said = said; self.decision = decision } }
    public enum Outcome: Equatable, Sendable { case did(String), stopped(String), idle }

    public let pack: StagePack
    public let skills: [Skill]
    public private(set) var world: SampleWorld
    public private(set) var queue: [PlannedStep] = []
    public private(set) var log: [Entry] = []
    public private(set) var pending: Ask?
    public var paused = false
    /// The presenter has taken over by hand: narration is noted but drives nothing.
    public var takenOver = false
    public var today: () -> Date
    private var undo: [SampleWorld] = []
    private var last: (text: String, at: Date)?

    public init(pack: StagePack, today: @escaping () -> Date = Date.init) {
        self.pack = pack; self.skills = pack.skills(); self.world = SampleWorld(pack); self.today = today
    }

    /// A phrase heard or typed. Plans; the steps then run one at a time with `step()`.
    @discardableResult
    public func hear(_ raw: String) -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        let now = today()
        // Speech can deliver the same phrase twice: once is enough
        if let l = last, l.text.lowercased() == text.lowercased(), now.timeIntervalSince(l.at) < 3 { return note(text, "Repeat ignored.") }
        last = (text, now)
        if takenOver { return note(text, "You have control: nothing done.") }
        let records = pack.recordNames
        let c = Asking.correct(text, pending: pending, skills: skills, records: records, today: now)
        if c.isCorrection, c.ask == nil { return note(text, "Pause: a correction, but nothing to correct.") }
        let ask = c.ask ?? Asking.read(text, skills: skills, records: records, today: now)
        if ask.cues.isEmpty, ask.record == nil, ask.ambiguous.isEmpty, ask.unseenName == nil, ask.values.isEmpty || !ask.excluded.isEmpty {
            let not = ask.excluded.compactMap { id in skills.first { $0.id == id }?.cue }
            return note(text, not.isEmpty ? "Narration: nothing to do." : "Not doing: \(not.joined(separator: ", ")).")
        }
        // A record named on its own: open it
        var a = ask
        if a.cues.isEmpty, a.record != nil, let open = skills.first(where: { $0.steps.first?.kind == .choose && $0.steps.count == 1 }) { a.cues = [open.id] }
        queue = []
        switch Planner.plan(a, skills: skills, now: world.facts) {
        case .hold(let why): return note(text, "Pause: \(why)")
        case .steps(let s, let notes):
            pending = a; queue = s
            let what = s.isEmpty ? "Already showing that." : s.map(describe).joined(separator: " → ")
            return note(text, (c.isCorrection ? "Corrected. " : "") + what + (notes.isEmpty ? "" : " (\(notes.joined(separator: " ")))"))
        }
    }

    /// Runs the next step, unless paused. Stops (and clears what's left) at a protected step or a mismatch.
    @discardableResult
    public func step() -> Outcome {
        guard !paused, !takenOver, let s = queue.first else { return .idle }
        if s.needsConfirmation {
            queue = []
            return stop("Stopped before \(describe(s)): it would act outside the sample, so it isn't done on stage.")
        }
        let before = world
        switch Rehearser.step(s, in: &world, confirmed: false) {
        case .done: undo.append(before); queue.removeFirst(); return .did(describe(s))
        case .paused(let why), .mismatch(let why): world = before; queue = []; return stop(why)
        }
    }

    /// Runs every queued step now (tests and the smoke check; the app paces them).
    public func runAll() -> [Outcome] { var out: [Outcome] = []; while case let o = step(), o != .idle { out.append(o); if case .stopped = o { break } }; return out }

    /// The presenter acts in the sample by hand: anything queued is dropped, and narration stops driving
    /// until they hand back.
    public func manual(_ a: Act) {
        queue = []; undo.append(world); world.perform(a)
        log.append(Entry(said: "(by hand)", decision: describe(a)))
    }
    public func back() { queue = []; if let w = undo.popLast() { world = w }; pending = nil }
    public func reset() { queue = []; undo = []; world = SampleWorld(pack); pending = nil; last = nil }
    public var canGoBack: Bool { !undo.isEmpty }

    private func stop(_ why: String) -> Outcome { log.append(Entry(said: "", decision: why)); return .stopped(why) }
    private func note(_ said: String, _ d: String) -> String { log.append(Entry(said: said, decision: d)); return d }
    func describe(_ s: PlannedStep) -> String { describe(s.act) }
    func describe(_ a: Act) -> String {
        switch a.kind {
        case .choose: return "open \(a.target)"
        case .press: return "\(a.target)"
        case .enter: return "\(a.target): \(a.value ?? "")"
        }
    }
}
