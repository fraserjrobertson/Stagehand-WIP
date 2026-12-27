import Foundation
import PassiveCore

/// A stage pack: an isolated sample app (its records, tabs, fields and buttons), lessons that demonstrate
/// its small paths, and a rehearsal script. All app vocabulary lives here, in data.
public struct StagePack: Codable, Sendable, Equatable {
    public struct Record: Codable, Sendable, Equatable {
        public var name: String
        public var details: [String: String] = [:]
        public var history: [String] = []
    }
    public struct Button: Codable, Sendable, Equatable {
        public var label: String
        public var tab: String
        /// Facts it sets in the sample ("{record}" is the open record). Effect-free buttons only.
        public var sets: [String: String] = [:]
        /// "external": a protected action (send, book). Never carried out on stage.
        public var effect: String = "none"
    }
    public struct Sample: Codable, Sendable, Equatable {
        public var title: String
        public var records: [Record]
        public var tabs: [String]
        public var fields: [String: [String]] = [:]
        public var buttons: [Button] = []
    }
    public struct Lesson: Codable, Sendable, Equatable {
        public var cues: [String]
        public var setup: [Act] = []
        public var demo: [Act]
    }
    public struct Line: Codable, Sendable, Equatable { public var say: String; public var note: String = "" }

    public var name: String
    public var sample: Sample
    public var lessons: [Lesson]
    public var script: [Line] = []

    public var recordNames: [String] { sample.records.map(\.name) }

    /// Learns every lesson in a private copy of the sample, with the existing teacher. One skill per cue.
    public func skills() -> [Skill] {
        var out: [Skill] = []
        for (i, l) in lessons.enumerated() {
            var w = SampleWorld(self); w.teaching = true
            for a in l.setup { w.perform(a) }
            var ev: [Evidence] = []
            for a in l.demo { let b = w.facts; w.perform(a); ev.append(Evidence(before: b, act: a, after: w.facts)) }
            guard let s = Teacher.learn(ev, cue: l.cues.first ?? "lesson \(i)", records: recordNames, id: "lesson\(i)") else { continue }
            for (j, c) in l.cues.enumerated() { var k = s; k.id = "lesson\(i).\(j)"; k.cue = c; out.append(k) }
        }
        return out
    }

    public static func load(_ data: Data) throws -> StagePack { try JSONDecoder().decode(StagePack.self, from: data) }
}

/// The isolated sample app's state. Its rules come from the pack. Protected buttons do nothing on stage;
/// only while teaching (in a private copy) do they mark an effect, so lessons learn that they're protected.
public struct SampleWorld: World, Sendable, Equatable {
    public let pack: StagePack
    public var selected: String?
    public var tab: String?
    public var form: [String: String] = [:]
    public var shown: [String: String] = [:]
    public var teaching = false
    public var effects: [String: String] = [:]
    public var refused: [String] = []

    public init(_ pack: StagePack) { self.pack = pack }

    public var record: StagePack.Record? { pack.sample.records.first { $0.name == selected } }

    public var facts: Facts {
        var f: Facts = [:]
        f["selected"] = selected; f["tab"] = tab
        for (k, v) in form { f["form.\(k)"] = v }
        for (k, v) in shown { f[k] = v }
        for (k, v) in effects { f["effect.\(k)"] = v }
        return f
    }

    public mutating func perform(_ a: Act) {
        switch a.kind {
        case .choose:
            guard pack.recordNames.contains(a.target) else { return }
            if a.target != selected { form = [:]; shown = [:] }
            selected = a.target; tab = pack.sample.tabs.first
        case .press:
            guard let r = selected else { return }
            if pack.sample.tabs.contains(a.target) { tab = a.target; return }
            guard let b = pack.sample.buttons.first(where: { $0.label == a.target }), b.tab == tab else { return }
            if b.effect != "none" {
                if teaching { effects[b.label] = r } else { refused.append(b.label) }
                return
            }
            for (k, v) in b.sets { shown[k] = v.replacingOccurrences(of: Slot.record, with: r) }
        case .enter:
            guard let t = tab, pack.sample.fields[t]?.contains(a.target) == true, let v = a.value else { return }
            form[a.target] = v
        }
    }
}
