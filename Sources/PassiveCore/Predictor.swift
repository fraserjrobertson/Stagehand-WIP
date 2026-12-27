import Foundation

/// The passive controller's decision: the one next interaction it would propose for this request on this
/// surface, or why it holds. It never acts; nothing here can reach an app.
public struct Predictor: Sendable {
    /// An observation older than this (seconds) when the phrase ends is too old to act on.
    public var maxAge: Double
    /// A request whose phrase ended longer ago than this (seconds) is too old to act on.
    public var maxRequestAge: Double
    public init(maxAge: Double = 1.5, maxRequestAge: Double = 4) { self.maxAge = maxAge; self.maxRequestAge = maxRequestAge }

    public struct Context: Sendable {
        public var chosen: SurfaceID?
        public var observation: Snapshot?
        public var utterance: Utterance
        /// The presenter changed something by hand at this time (session clock), if they did.
        public var manualChangeAt: Double?
        public var pack: Pack
        /// When the decision is made (session clock). Nil: at the end of the phrase.
        public var now: Double?
        public init(chosen: SurfaceID?, observation: Snapshot?, utterance: Utterance, manualChangeAt: Double? = nil, pack: Pack, now: Double? = nil) {
            self.chosen = chosen; self.observation = observation; self.utterance = utterance
            self.manualChangeAt = manualChangeAt; self.pack = pack; self.now = now
        }
    }

    public func predict(_ c: Context) -> Prediction {
        let req = Interpreter.read(c.utterance.text, pack: c.pack)
        let excluded = req.excluded.map(\.name)
        let values = Values.read(c.utterance.text)
        func hold(_ r: HoldReason, _ note: String, candidates: [String] = []) -> Prediction {
            var p = Prediction(kind: .hold, capability: req.requested.first?.name, hold: r, excluded: excluded, notes: [note], candidates: candidates)
            p.values = values
            return p
        }
        // No pack: say so plainly, rather than reading it as narration
        if c.pack.capabilities.isEmpty { return hold(.noPack, "No pack loaded: load one to get suggestions.") }
        func propose(_ p: Prediction) -> Prediction { var p = p; p.values = values; return p }

        // 1. What is asked for. Nothing asked: narration. Only exclusions: nothing to do.
        let wanted = req.requested.filter { cap in !req.excluded.contains(cap) }
        if req.requested.contains(where: { req.excluded.contains($0) }) {
            return hold(.conflictingRequest, "The same thing was asked for and ruled out.")
        }
        guard let cap = wanted.first else {
            if !req.excluded.isEmpty { return hold(.onlyExcluded, "Only something to avoid was said: \(excluded.joined(separator: ", ")).") }
            return Prediction(kind: .narration, excluded: excluded, notes: ["No request heard."])
        }

        // 2. The surface: the chosen one, frontmost, observed recently and after any manual change
        guard let chosen = c.chosen, let obs = c.observation else { return hold(.noSurface, "No surface chosen or observed.") }
        guard obs.surface == chosen else { return hold(.wrongWindow, "The observation is of another window than the one chosen.") }
        guard obs.frontmost else { return hold(.wrongWindow, "The chosen window isn't in front.") }
        guard !obs.missing.contains("identity") else {
            return hold(.wrongWindow, "Another window looks exactly like the chosen one, in the same place; can't tell which is which.")
        }
        if let now = c.now, now - c.utterance.end > maxRequestAge {
            return hold(.staleRequest, String(format: "The request ended %.1fs ago; say it again.", now - c.utterance.end))
        }
        if obs.capturedAt - c.utterance.end > maxAge {
            return hold(.staleObservation, "The observation is from well after the request; the screen may have moved on.")
        }
        if c.utterance.end - obs.capturedAt > maxAge {
            return hold(.staleObservation, String(format: "The observation is %.1fs older than the request.", c.utterance.end - obs.capturedAt))
        }
        if let m = c.manualChangeAt, m >= obs.capturedAt {
            return hold(.staleObservation, "Something was changed by hand since the last observation.")
        }

        // 3. The record, for a capability that acts on one
        var target: Element?
        if cap.scope == "record" {
            switch bind(req, obs) {
            case .record(let row, let note): target = row; _ = note
            case .hold(let r, let note, let cands): return hold(r, note, candidates: cands)
            }
        }

        // 4. The control that does it: inside the target record if there is one there, else on the surface
        let label = Words.tokens(cap.control)
        let controls = obs.elements.filter { $0.role != "row" && $0.enabled && Words.tokens($0.label) == label }
        let effectNote = cap.effect == .none ? [] : ["\(cap.name) has an \(cap.effect.rawValue) effect: confirm before it happens."]
        if let t = target {
            let inRows = controls.filter { $0.container == t.id }
            if inRows.count > 1 {
                return hold(.ambiguousControl, "\(inRows.count) \(cap.control) controls in the row for \(t.label).")
            }
            if let inRow = inRows.first {
                return propose(Prediction(kind: .propose, interaction: "press", record: t.label, control: inRow.label, capability: cap.name,
                                  requiresConfirmation: cap.effect != .none, excluded: excluded,
                                  notes: ["Press \(inRow.label) in the row for \(t.label)."] + effectNote))
            }
            if !t.selected {
                if obs.missing.contains("selection") { return hold(.missingEvidence, "Can't see which record is selected.") }
                return propose(Prediction(kind: .propose, interaction: "select", record: t.label, capability: cap.name, excluded: excluded,
                                  notes: ["Select \(t.label) first; it isn't the selected record."]))
            }
        }
        let loose = controls.filter { $0.container == nil }
        guard !loose.isEmpty else {
            return hold(.controlNotVisible, "Can't see the \(cap.control) control on this surface.")
        }
        guard loose.count == 1 else {
            return hold(.ambiguousControl, "\(loose.count) \(cap.control) controls and nothing to tell them apart.")
        }
        return propose(Prediction(kind: .propose, interaction: "press", record: target?.label, control: loose[0].label, capability: cap.name,
                          requiresConfirmation: cap.effect != .none, excluded: excluded,
                          notes: ["Press \(loose[0].label)" + (target.map { " for \($0.label)" } ?? "") + "."] + effectNote))
    }

    enum Binding { case record(Element, String), hold(HoldReason, String, [String]) }

    /// Which record the request means: one named (wholly, or uniquely in part), else the selected one.
    /// A name that isn't on the surface never falls back to another record; "any" is only taken when said.
    func bind(_ req: Request, _ obs: Snapshot) -> Binding {
        let rows = obs.rows
        let rowWords: [(Element, [String])] = rows.map { ($0, Words.tokens($0.label).map(Words.base)) }
        if !req.names.isEmpty {
            // Whole names said: every word of a record’s name
            let whole = rowWords.filter { _, w in Words.contains(req.tokens, w) != nil }
            if let best = whole.max(by: { $0.1.count < $1.1.count }), whole.filter({ $0.1.count == best.1.count }).count == 1 {
                return .record(best.0, "named")
            }
            // Part of a name (a first name only) — unique, or ambiguous
            // A partial match needs every word of a name said to be in the record’s name: a first name fits,
            // a full name with another surname doesn’t (a different surname is a different person, not a partial match)
            let partial = rowWords.filter { _, w in req.names.contains { name in Set(name).isSubset(of: Set(w)) } }
            if partial.count == 1 { return .record(partial[0].0, "named in part") }
            if partial.count > 1 {
                return .hold(.ambiguousRecord, "\(partial.count) records match “\(req.names.map { $0.joined(separator: " ") }.joined(separator: ", "))”.",
                             partial.map(\.0.label))
            }
            return .hold(.namedRecordNotVisible, "“\(req.names.map { $0.joined(separator: " ") }.joined(separator: ", "))” isn’t on this surface.", [])
        }
        if obs.missing.contains("selection") { return .hold(.missingEvidence, "Can't see which record is selected.", []) }
        let selected = rows.filter(\.selected)
        let hovered = rows.filter(\.hovered)
        if req.deictic, let h = hovered.first, !selected.contains(h) {
            return .hold(.selectionHoverConflict, "“This” could be the selected or the pointed-at record.",
                         (selected + [h]).map(\.label))
        }
        if selected.count == 1 { return .record(selected[0], "selected") }
        if selected.count > 1 { return .hold(.ambiguousRecord, "Several records are selected.", selected.map(\.label)) }
        if req.explicitAny, let first = rows.first { return .record(first, "any") }
        return .hold(.noTarget, "No record named or selected.", [])
    }
}

/// Request versions, so a late observation or result for an older request is ignored, and a manual change
/// invalidates what was predicted.
public struct Session: Sendable {
    public private(set) var version = 0
    public private(set) var manualChangeAt: Double?
    public private(set) var latest: Snapshot?
    public init() {}

    /// A new request: anything still arriving for older ones is ignored. Returns the new version.
    public mutating func newRequest() -> Int { version += 1; return version }

    /// An observation taken for request `forVersion`. False (and ignored) if a newer request has started.
    @discardableResult
    public mutating func accept(_ o: Snapshot, forVersion v: Int) -> Bool {
        guard v == version else { return false }
        if let l = latest, l.capturedAt > o.capturedAt { return false }
        latest = o
        return true
    }

    public mutating func noteManualChange(at t: Double) { manualChangeAt = t }
}
