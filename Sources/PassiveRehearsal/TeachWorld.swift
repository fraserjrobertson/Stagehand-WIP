import Foundation
import PassiveCore

/// A made-up bookings app with its own state, for teaching and rehearsing. Its rules live here, not in the
/// planner: the planner only sees the facts it reports. Nothing here touches another app.
public struct BookingsWorld: World, Sendable, Equatable {
    public static let people = ["Alex Chen", "Priya Shah", "Sam Okafor", "Flat 12", "Flat 21"]
    public var selected: String?
    public var panel: String?          // "details" when a record's details are open
    public var date: String?
    public var bookedFor: String?
    public var bookedOn: String?
    public var sentTo: String?
    /// A fault to rehearse against: choosing picks the row below instead.
    public var slipsToNextRow = false
    public var log: [String] = []

    public init() {}

    public var controls: [String] {
        var c = ["Details"]
        if panel == "details" { c += ["Book", "Send"] }
        return c
    }

    public var facts: Facts {
        var f: Facts = [:]
        f["selected"] = selected; f["open"] = panel; f["date"] = date
        f["booking.record"] = bookedFor; f["booking.date"] = bookedOn
        f["effect.sent"] = sentTo
        return f
    }

    public mutating func perform(_ a: Act) {
        switch (a.kind, a.target) {
        case (.choose, let r) where Self.people.contains(r):
            var pick = r
            if slipsToNextRow, let i = Self.people.firstIndex(of: r) { pick = Self.people[(i + 1) % Self.people.count] }
            if pick != selected { panel = nil; date = nil }
            selected = pick; log.append("chose \(pick)")
        case (.press, "Details") where selected != nil: panel = "details"; log.append("opened details")
        case (.enter, "Date") where panel == "details": date = a.value; log.append("entered date \(a.value ?? "")")
        case (.press, "Book") where panel == "details" && date != nil:
            bookedFor = selected; bookedOn = date; log.append("booked \(selected!) on \(date!)")
        case (.press, "Send") where panel == "details": sentTo = selected; log.append("SENT to \(selected!) (synthetic)")
        default: log.append("nothing happened for \(a.kind.rawValue) \(a.target)")
        }
    }
}

/// Taught skills, kept apart from packs and live rules: rehearsal-only, saved in their own local file.
public struct SkillBook: Codable, Sendable, Equatable {
    public var note = "Rehearsal teaching only. Not trusted for live use."
    public var skills: [Skill] = []
    public init() {}

    public static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PassiveProof/Rehearsal/taught-skills.json")
    }
    public static func load(from url: URL = file) -> SkillBook {
        (try? JSONDecoder().decode(SkillBook.self, from: Data(contentsOf: url))) ?? SkillBook()
    }
    public func save(to url: URL = file) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(self).write(to: url, options: .atomic)
    }
}

/// Records teaching on the bookings world: each interaction with the facts before and after.
public struct TeachingRun {
    public var world: BookingsWorld
    public var evidence: [Evidence] = []
    public init(from world: BookingsWorld) { self.world = world }
    public mutating func act(_ a: Act) {
        let before = world.facts
        world.perform(a)
        evidence.append(Evidence(before: before, act: a, after: world.facts))
    }
    public func learn(cue: String) -> Skill? { Teacher.learn(evidence, cue: cue, records: BookingsWorld.people) }
}

/// Three small paths taught separately, each on its own record and date, as a presenter would.
public enum TeachDemo {
    public static func skills() -> [Skill] {
        var out: [Skill] = []
        var t = TeachingRun(from: BookingsWorld())
        t.act(Act(.choose, "Alex Chen")); t.act(Act(.press, "Details"))
        out.append(t.learn(cue: "open the details")!)
        var w = BookingsWorld(); w.perform(Act(.choose, "Sam Okafor")); w.perform(Act(.press, "Details"))
        t = TeachingRun(from: w)
        t.act(Act(.enter, "Date", value: "2027-01-08")); t.act(Act(.press, "Book"))
        out.append(t.learn(cue: "book a visit")!)
        t = TeachingRun(from: w)
        t.act(Act(.press, "Send"))
        out.append(t.learn(cue: "send it")!)
        return out
    }
}
