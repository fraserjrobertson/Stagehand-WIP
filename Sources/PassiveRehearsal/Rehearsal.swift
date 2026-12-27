import Foundation
import PassiveCore

/// A permission-free rehearsal: synthetic screens and typed speech, run through the same predictor as
/// live observation. All names here are made up.
public struct RehearsalScreen: Sendable, Hashable {
    public var records: [String] = ["Alex Chen", "Alex Moore", "Priya Shah", "Sam Okafor"]
    public var selected: Int? = 0
    public var hovered: Int?
    /// A History button inside every row, as well as the toolbar one.
    public var rowButtons = false
    /// Two History buttons inside the selected row (a confusing layout).
    public var duplicateInRow = false
    public var toolbar: [String] = ["History", "Archive", "Send"]
    /// The chosen window is in front.
    public var frontmost = true
    /// Observing a lookalike window instead of the one chosen.
    public var lookalike = false
    /// Another window of the same app, same title, exactly on top of the chosen one.
    public var overlappingTwin = false
    /// How old the observation is when you finish speaking (seconds).
    public var age: Double = 0.2
    /// Something was changed by hand after the observation.
    public var manualChange = false
    /// The selection can't be seen.
    public var hideSelection = false

    public init() {}

    public static let chosen = SurfaceID(app: "rehearsal.records", pid: 1, window: "Records")

    public func snapshot(at t: Double) -> Snapshot {
        var els = toolbar.map { Element(id: "toolbar/\($0)", role: "button", label: $0) }
        for (i, n) in records.enumerated() {
            let row = "row\(i)"
            els.append(Element(id: row, role: "row", label: n, selected: !hideSelection && i == selected, hovered: i == hovered))
            els.append(Element(id: row + "/name", role: "text", label: n, container: row))
            if rowButtons { els.append(Element(id: row + "/history", role: "button", label: "History", container: row)) }
            if duplicateInRow && i == selected {
                if !rowButtons { els.append(Element(id: row + "/history", role: "button", label: "History", container: row)) }
                els.append(Element(id: row + "/history2", role: "button", label: "History", container: row))
            }
        }
        let surface = lookalike ? SurfaceID(app: Self.chosen.app, pid: 1, window: "Records (copy)") : Self.chosen
        return Snapshot(surface: surface, frontmost: frontmost, capturedAt: t - age, elements: els,
                        missing: (hideSelection ? ["selection"] : ["hover"].filter { _ in hovered == nil }) + (overlappingTwin ? ["identity"] : []), source: "rehearsal")
    }

    public static let pack = Pack(name: "Rehearsal records (synthetic)", capabilities: [
        Capability(name: "Show history", cues: ["history", "show the history", "past changes"], control: "History", scope: "record", effect: .none),
        Capability(name: "Archive record", cues: ["archive", "put away"], control: "Archive", scope: "record", effect: .external),
        Capability(name: "Send record", cues: ["send", "send it", "email it"], control: "Send", scope: "record", effect: .external),
    ])

    /// Things to try, each with a set-up and what a careful presenter's assistant should do.
    public static let examples: [(title: String, say: String, screen: RehearsalScreen, expect: String)] = {
        var s = RehearsalScreen()
        var out: [(String, String, RehearsalScreen, String)] = []
        out.append(("Named and selected", "Show Alex Chen's history", s, "Press History for Alex Chen"))
        out.append(("Named, not selected", "Now show Priya Shah's history", s, "Select Priya Shah first"))
        out.append(("Two Alexes", "Let's look at Alex's history", s, "Hold: which Alex?"))
        var h = s; h.hovered = 1
        out.append(("Pointing while hovering elsewhere", "Show this one's history", h, "Hold: selected or pointed at?"))
        out.append(("Not on screen", "Show Jordan Lee's history", s, "Hold: not on this screen (never ‘any’)"))
        out.append(("Don't send", "Show Alex Chen's history, but don't send it", s, "Press History; never Send"))
        out.append(("Only a negation", "Don't send it yet", s, "Hold: nothing to do"))
        out.append(("Has an effect", "Send it to Alex Chen", s, "Press Send — needs your confirmation"))
        var f = s; f.frontmost = false
        out.append(("Wrong window in front", "Show Alex Chen's history", f, "Hold: wrong window"))
        var l = s; l.lookalike = true
        out.append(("Lookalike window", "Show Alex Chen's history", l, "Hold: wrong window"))
        var tw = s; tw.overlappingTwin = true
        out.append(("Identical window on top", "Show Alex Chen's history", tw, "Hold: wrong window (can't tell which)"))
        var o = s; o.age = 5
        out.append(("Old observation", "Show Alex Chen's history", o, "Hold: stale observation"))
        var m = s; m.manualChange = true
        out.append(("Changed by hand", "Show Alex Chen's history", m, "Hold: stale observation"))
        var d = s; d.duplicateInRow = true
        out.append(("Two History buttons in one row", "Show Alex Chen's history", d, "Hold: which History?"))
        var r = s; r.rowButtons = true
        out.append(("History in every row", "Show Alex Moore's history", r, "Press History in Alex Moore's row"))
        out.append(("A date said", "Show Sam Okafor's history for the 13th of January", s, "Select Sam Okafor; date noted"))
        out.append(("Narration", "This is where the details live", s, "Narration: nothing to do"))
        return out.map { (title: $0.0, say: $0.1, screen: $0.2, expect: $0.3) }
    }()

    /// Predict for typed words on this screen, at session time `t`.
    public func predict(_ words: String, at t: Double, pack: Pack = RehearsalScreen.pack) -> Prediction {
        let snap = snapshot(at: t)
        let u = Utterance(text: words, start: t - 1, end: t)
        return Predictor().predict(.init(chosen: Self.chosen, observation: snap, utterance: u,
                                         manualChangeAt: manualChange ? snap.capturedAt + 0.05 : nil, pack: pack, now: t))
    }
}

/// One line describing a prediction, for the console.
public func describe(_ p: Prediction) -> String {
    let values = p.values.isEmpty ? "" : " · heard " + p.values.map { "\($0.kind) \($0.value)" }.joined(separator: ", ")
    switch p.kind {
    case .narration: return "Narration: nothing to do" + values
    case .hold: return "Hold: \(p.hold?.rawValue ?? "?")" + (p.candidates.isEmpty ? "" : " (\(p.candidates.joined(separator: " / ")))") + values
    case .propose:
        let what = p.interaction == "select" ? "Select \(p.record ?? "?")" : "Press \(p.control ?? "?")" + (p.record.map { " for \($0)" } ?? "")
        return what + (p.requiresConfirmation ? " — needs your confirmation" : "")
            + (p.excluded.isEmpty ? "" : " · never: \(p.excluded.joined(separator: ", "))") + values
    }
}
