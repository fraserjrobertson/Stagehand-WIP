import Foundation

/// A goal from an older demo pack, read as a hint for review. Nothing in it is trusted: not its clicks,
/// not its "sends or publishes" flag (absent doesn't mean safe), not its addresses, not its shortcuts.
public struct Hint: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// Words the presenter used for it: candidate cues.
    public var cues: [String]
    /// Clicks it recorded that were named by their words: candidate controls, unverified.
    public var candidateControls: [String]
    /// Items it picked from a list: candidate values, unverified.
    public var candidateValues: [String]
    /// What was left out or ignored, said plainly for review.
    public var notes: [String]

    /// Make a capability from a reviewed hint. Its effect is always unknown, so anything it proposes needs
    /// the presenter's confirmation until it's verified.
    public func capability(control: String, scope: String) -> Capability {
        Capability(name: name, cues: cues, control: control, scope: scope, effect: .unknown)
    }
}

public enum LegacyHints {
    /// The older pack format, read leniently: every field optional.
    struct OldPack: Decodable { var name: String?; var goals: [OldGoal]? }
    struct OldGoal: Decodable {
        var id: String?; var name: String?; var phrases: [String]?; var steps: [String]?
        var guarded: Bool?; var choices: [String]?; var sameAs: String?; var backups: [String: [String]]?
    }

    public enum Failure: Error, Equatable { case notAPack }

    /// Hints from a copy of an older pack's JSON. Pure: reads bytes, writes nothing.
    public static func parse(_ data: Data) throws -> (pack: String, hints: [Hint]) {
        guard let old = try? JSONDecoder().decode(OldPack.self, from: data), let goals = old.goals else { throw Failure.notAPack }
        let hints = goals.enumerated().map { i, g -> Hint in
            let steps = g.steps ?? []
            var notes: [String] = []
            var controls: [String] = []
            var dropped = (address: 0, place: 0, typed: 0, waits: 0)
            for s in steps {
                let l = s.lowercased()
                if l.hasPrefix("go ") || l.contains("://") { dropped.address += 1 }
                else if l.hasPrefix("css:") || l.hasPrefix("icon:") { dropped.place += 1 }
                else if l.hasPrefix("type ") { dropped.typed += 1 }
                else if l.hasPrefix("wait ") { dropped.waits += 1 }
                else if !controls.contains(s), s.count <= 60 { controls.append(s) }
            }
            if dropped.address > 0 { notes.append("\(dropped.address) web address step(s) dropped") }
            if dropped.place > 0 { notes.append("\(dropped.place) page-position or picture step(s) dropped") }
            if dropped.typed > 0 { notes.append("\(dropped.typed) typing step(s) dropped (values not kept)") }
            if dropped.waits > 0 { notes.append("\(dropped.waits) wait step(s) dropped") }
            notes.append(g.guarded == true ? "It was marked as sending or publishing: treat as having an effect"
                                           : "Not marked as sending or publishing, which proves nothing: effect unknown")
            if g.sameAs != nil { notes.append("A learned shortcut: ignored until verified") }
            if !(g.backups ?? [:]).isEmpty { notes.append("Learned backup clicks: ignored until verified") }
            notes.append("Unverified: review before use")
            return Hint(id: g.id ?? "hint-\(i)", name: g.name ?? "Goal \(i + 1)",
                        cues: Array((g.phrases ?? []).prefix(10)), candidateControls: controls,
                        candidateValues: Array((g.choices ?? []).prefix(80)), notes: notes)
        }
        return (old.name ?? "Older pack", hints)
    }
}
