import Foundation

// Teaching by example, planning by composition, rehearsing step by step. Site-neutral: an app is seen only
// as facts (key = value) before and after each interaction; effects are facts under "effect.".

/// What the interface showed: e.g. "selected" = a record, "open" = a panel. Keys and values come from the
/// adapter or simulator, never from this file.
public typealias Facts = [String: String]

/// One interaction: choose a record, press a control, or enter a value into a field.
public struct Act: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case choose, press, enter }
    public var kind: Kind
    public var target: String
    public var value: String?
    public init(_ kind: Kind, _ target: String, value: String? = nil) { self.kind = kind; self.target = target; self.value = value }
}

/// What the presenter did, with the facts before and after: the teaching evidence. Kept as it was seen.
public struct Evidence: Codable, Hashable, Sendable {
    public var before: Facts
    public var act: Act
    public var after: Facts
    public init(before: Facts, act: Act, after: Facts) { self.before = before; self.act = act; self.after = after }
}

/// A slot in a taught step or fact: a literal, or "{record}" / "{date}" / "{number}" to be filled per request.
public enum Slot { public static let record = "{record}"; public static func of(_ kind: String) -> String { "{\(kind)}" } }

/// A small path taught in rehearsal: the presenter's own cue, the steps with slots, what it needs first and
/// what it brings about. Rehearsal-scoped and unverified for live use: never a trusted live rule.
public struct Skill: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var cue: String
    public var steps: [Act]
    public var requires: Facts
    public var provides: Facts
    public var effect: Effect
    public var evidence: [Evidence]
    /// What each step changed when it was taught, in slots: checked after that step in rehearsal.
    public var checks: [Facts] = []
    public var scope = "rehearsal"
}

public enum Teacher {
    /// Learns a skill from what the presenter did. Records chosen become the {record} slot and values entered
    /// become slots of their kind, so the skill can be used with others. What it changed is what it provides;
    /// what stayed the same around it is what it needed (from one example: specific, not general).
    public static func learn(_ ev: [Evidence], cue: String, records: [String], id: String = UUID().uuidString) -> Skill? {
        guard let first = ev.first, let last = ev.last else { return nil }
        var record: String?
        var valueSlots: [String: String] = [:]   // literal → slot
        var steps: [Act] = []
        for e in ev {
            var a = e.act
            if a.kind == .choose, records.contains(a.target) { record = a.target; a.target = Slot.record }
            if a.kind == .enter, let v = a.value, let kind = Values.kind(of: v) { valueSlots[v] = Slot.of(kind); a.value = Slot.of(kind) }
            steps.append(a)
        }
        // A record already open when teaching started also counts as the record
        if record == nil { record = records.first { r in first.before.values.contains(r) } }
        // A date already on screen when teaching started is a slot too, not a literal
        func general(_ v: String) -> String {
            if v == record { return Slot.record }
            if let s = valueSlots[v] { return s }
            return Values.kind(of: v) == "date" && v.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil ? Slot.of("date") : v
        }
        let changed = Set(last.after.keys).union(first.before.keys).filter { first.before[$0] != last.after[$0] }
        var provides: Facts = [:], requires: Facts = [:]
        for k in changed { provides[k] = last.after[k].map(general) ?? "" }
        for (k, v) in first.before where !changed.contains(k) && !k.hasPrefix("effect.") && !ev.contains(where: { $0.after[k] != v }) {
            requires[k] = general(v)
        }
        let effect: Effect = changed.contains { $0.hasPrefix("effect.") } ? .external : .none
        let checks = ev.map { e in
            Dictionary(uniqueKeysWithValues: Set(e.before.keys).union(e.after.keys).filter { e.before[$0] != e.after[$0] }
                .map { ($0, e.after[$0].map(general) ?? "") })
        }
        return Skill(id: id, cue: cue, steps: steps, requires: requires, provides: provides, effect: effect, evidence: ev, checks: checks)
    }
}

// MARK: - Requests and corrections

/// What a request asks for, in slots: the record, values, which skills, and which are ruled out.
public struct Ask: Sendable, Equatable {
    public var text: String
    public var record: String?
    public var values: [String: String] = [:]
    public var cues: [String] = []
    public var excluded: [String] = []
    public var unseenName: String?
    /// A name said that fits more than one record (a first name two records share): never guessed.
    public var ambiguous: [String] = []
}

public enum Asking {
    static let corrections = ["actually", "sorry", "i mean", "rather", "no,", "make that", "instead"]

    /// Reads a request against the taught skills and the records on screen.
    public static func read(_ text: String, skills: [Skill], records: [String], today: Date = Date()) -> Ask {
        var a = Ask(text: text)
        let toks = Words.tokens(text)
        // A record named in full ("Flat 12"), else in part when that fits only one (a first name)
        let whole = records.filter { Words.contains(toks, Words.tokens($0)) != nil }
        if let best = whole.max(by: { $0.count < $1.count }) { a.record = best }
        let pack = Pack(name: "", capabilities: skills.map { Capability(name: $0.id, cues: [$0.cue], control: $0.cue, scope: "record", effect: $0.effect) })
        if a.record == nil {
            // Days and months are values, not names
            let names = Interpreter.names(in: text, pack: pack).filter { n in !n.allSatisfy { Values.days.contains($0) || Values.months.contains($0) } }
            let partial = records.filter { r in names.contains { Set($0).isSubset(of: Set(Words.tokens(r))) } }
            if partial.count == 1 { a.record = partial[0] }
            else if partial.count > 1 { a.ambiguous = partial }
            else if let n = names.first { a.unseenName = n.joined(separator: " ") }
        }
        // Typed in lower case: a record whose distinctive word was said, if only one has it
        if a.record == nil, a.unseenName == nil, a.ambiguous.isEmpty {
            let fits = records.filter { r in Words.tokens(r).contains { w in Int(w) == nil && w.count > 2 && toks.contains(w) } }
            if fits.count == 1 { a.record = fits[0] } else if fits.count > 1 { a.ambiguous = fits }
        }
        for v in Values.read(text, today: today) where a.values[v.kind] == nil { a.values[v.kind] = v.value }
        // A number that's part of the record's name isn't a separate value
        if let r = a.record, let n = a.values["number"], Words.tokens(r).contains(n) { a.values["number"] = nil }
        // Which skills: by the presenter's own cue words, at least half of them, per clause; negated clauses rule out
        let clauses = text.components(separatedBy: CharacterSet(charactersIn: ",.;!?")).flatMap { $0.components(separatedBy: " but ") }.flatMap { $0.components(separatedBy: " and ") }
        for c in clauses {
            let ct = Words.tokens(c)
            let negated = ct.contains { Words.negators.contains($0) }
            // "We could send it": a possibility mentioned, not asked for
            if !negated, ct.contains(where: hedges.contains) { continue }
            // Cues that fit this clause; when several do, only the best-fitting ones count
            // ("schedule a visit" fits fully; "confirm the visit" only half)
            var fits: [(Skill, Double)] = []
            for s in skills {
                let words = Words.tokens(s.cue).filter { !common.contains($0) }
                guard !words.isEmpty else { continue }
                let hit = words.filter { ct.contains($0) }.count
                guard hit * 2 >= words.count, hit > 0 else { continue }
                fits.append((s, Double(hit) / Double(words.count)))
            }
            let best = fits.map(\.1).max() ?? 0
            for (s, r) in fits where r == best {
                if negated { if !a.excluded.contains(s.id) { a.excluded.append(s.id) } }
                else if !a.cues.contains(s.id) { a.cues.append(s.id) }
            }
        }
        return a
    }

    static let hedges: Set<String> = ["could", "might", "would", "maybe", "perhaps"]
    static let common: Set<String> = ["at", "here's", "heres", "here", "their", "his", "her", "just", "see", "a", "an", "the", "it", "this", "that", "to", "on", "for", "of", "in", "and", "now", "then", "please", "let's", "lets", "we", "i", "can", "you", "go", "show", "open", "do"]

    /// A correction ("actually Monday") changes only what it names in the request still pending; anything else
    /// stays. Nil if it isn't a correction. With nothing pending it's unresolved, not a new request.
    public static func correct(_ text: String, pending: Ask?, skills: [Skill], records: [String], today: Date = Date()) -> (ask: Ask?, isCorrection: Bool) {
        let lower = text.lowercased().trimmingCharacters(in: .whitespaces)
        guard corrections.contains(where: { lower.hasPrefix($0) }) else { return (nil, false) }
        guard var p = pending else { return (nil, true) }
        let n = read(text, skills: skills, records: records, today: today)
        if let r = n.record { p.record = r }
        for (k, v) in n.values { p.values[k] = v }
        if !n.cues.isEmpty { p.cues = n.cues }
        p.excluded = Array(Set(p.excluded + n.excluded))
        p.text += " / " + text
        return (p, true)
    }
}

// MARK: - Planning by composition

public struct PlannedStep: Sendable, Equatable {
    public var skill: String
    public var act: Act
    /// Facts expected after this step (from what the skill provides, filled in for this request).
    public var expect: Facts
    public var needsConfirmation: Bool
}

public enum Plan: Sendable, Equatable {
    case steps([PlannedStep], notes: [String])
    case hold(String)
}

public enum Planner {
    /// Works back from what the request asks for to what each step needs, through taught skills, then checks
    /// forwards from the facts now. A skill whose needs are already true here is skipped; nothing is skipped
    /// on a guess. Skills with an effect are included only when asked for, and then need confirmation.
    public static func plan(_ ask: Ask, skills: [Skill], now: Facts, maxDepth: Int = 4) -> Plan {
        if let n = ask.unseenName { return .hold("“\(n)” isn’t on this screen.") }
        if !ask.ambiguous.isEmpty { return .hold("Which one: \(ask.ambiguous.joined(separator: " or "))?") }
        if let c = ask.cues.first(where: ask.excluded.contains) {
            return .hold("“\(skills.first { $0.id == c }?.cue ?? c)” was asked for and ruled out.")
        }
        var wanted = ask.cues.compactMap { id in skills.first { $0.id == id } }
        // A value said that a wanted skill doesn't take: a skill that takes it joins the plan
        // (only when nothing else was asked for or ruled out: "we won't look at it today" isn't a booking)
        for (kind, _) in ask.values where wanted.isEmpty && ask.excluded.isEmpty && !wanted.contains(where: { takes($0, kind) }) {
            if let s = skills.filter({ takes($0, kind) && !ask.excluded.contains($0.id) && $0.effect == .none }).min(by: { $0.steps.count < $1.steps.count }) {
                wanted.append(s)
            }
        }
        guard !wanted.isEmpty else { return .hold("No taught skill matches this.") }
        if wanted.contains(where: { $0.steps.contains { $0.target == Slot.record } || $0.requires.values.contains(Slot.record) || $0.provides.values.contains(Slot.record) }),
           ask.record == nil, now["selected"] == nil {
            return .hold("Which record? None was named or chosen.")
        }
        let record = ask.record ?? now["selected"]
        func fill(_ v: String) -> String? {
            if v == Slot.record { return record }
            if v.hasPrefix("{"), v.hasSuffix("}") { return ask.values[String(v.dropFirst().dropLast())] }
            return v
        }
        // Order: effect-free skills before ones with an effect; otherwise as asked
        wanted.sort { ($0.effect == .none ? 0 : 1) < ($1.effect == .none ? 0 : 1) }

        var out: [PlannedStep] = []
        var state = now
        var notes: [String] = []
        func add(_ s: Skill, depth: Int, chain: [String]) -> String? {
            guard depth <= maxDepth else { return "Too many steps to work out how to get there." }
            // What it needs that isn't true yet (after the steps planned so far)
            for (k, v) in s.requires.sorted(by: { $0.key < $1.key }) {
                guard let need = fill(v) else { return "“\(s.cue)” needs a \(v.dropFirst().dropLast()) that wasn't said." }
                if state[k] == need { continue }
                let providers = skills.filter { p in p.id != s.id && !chain.contains(p.id) && p.effect == .none && !ask.excluded.contains(p.id)
                    && p.provides[k].flatMap(fill) == need }
                guard let p = providers.min(by: { $0.steps.count < $1.steps.count }) else {
                    return "Nothing taught brings about \(k) = \(need), which “\(s.cue)” needs."
                }
                if let why = add(p, depth: depth + 1, chain: chain + [s.id]) { return why }
            }
            var expect: Facts = [:]
            for (k, v) in s.provides { if let f = fill(v) { expect[k] = f } else { return "“\(s.cue)” needs a value that wasn't said." } }
            // Already true here for this request: skip it (verified, not guessed)
            if s.effect == .none, !expect.isEmpty, expect.allSatisfy({ state[$0.key] == $0.value }) {
                notes.append("“\(s.cue)” is already done here."); return nil
            }
            for (i, a) in s.steps.enumerated() {
                var act = a
                if let t = fill(a.target) { act.target = t } else { return "No \(a.target) for “\(s.cue)”." }
                if let v = a.value { guard let f = fill(v) else { return "“\(s.cue)” needs a \(v.dropFirst().dropLast())." }; act.value = f }
                var check = i == s.steps.count - 1 ? expect : [:]
                if i < s.checks.count { for (k, v) in s.checks[i] { if let f = fill(v), check[k] == nil { check[k] = f } } }
                out.append(PlannedStep(skill: s.cue, act: act, expect: check,
                                       needsConfirmation: s.effect != .none && i == s.steps.count - 1))
            }
            state.merge(expect) { $1 }
            return nil
        }
        for s in wanted {
            if out.contains(where: { $0.skill == s.cue }) { continue }
            if let why = add(s, depth: 0, chain: []) { return .hold(why) }
        }
        return .steps(out, notes: notes)
    }

    static func takes(_ s: Skill, _ kind: String) -> Bool { s.steps.contains { $0.value == Slot.of(kind) } }
}

// MARK: - Rehearsing a plan against an independent world

/// Something to rehearse against: it keeps its own state and reports facts. Never an external app.
public protocol World {
    var facts: Facts { get }
    mutating func perform(_ a: Act)
}

public enum StepResult: Sendable, Equatable {
    case done(Facts)
    /// Paused before acting, with the reason.
    case paused(String)
    /// Acted, but the world doesn't show what was expected.
    case mismatch(String)
}

public enum Rehearser {
    /// One step: refuses a protected step without confirmation, then checks the world shows what was expected.
    public static func step<W: World>(_ s: PlannedStep, in world: inout W, confirmed: Bool = false) -> StepResult {
        if s.needsConfirmation && !confirmed {
            return .paused("“\(s.skill)” has an effect outside the screen. Confirm this exact step to rehearse it.")
        }
        world.perform(s.act)
        let seen = world.facts
        let wrong = s.expect.filter { seen[$0.key] != $0.value }.sorted { $0.key < $1.key }
        if let w = wrong.first {
            return .mismatch("Expected \(w.key) = \(w.value), but it shows \(seen[w.key] ?? "nothing"). Paused.")
        }
        return .done(seen)
    }
}
