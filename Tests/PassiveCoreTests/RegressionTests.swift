import Foundation
import XCTest
@testable import PassiveCore
@testable import PassiveRehearsal

final class RegressionTests: XCTestCase {
    let pack = RehearsalScreen.pack
    let surface = RehearsalScreen.chosen

    func predict(_ text: String, _ snap: Snapshot, end: Double = 10, now: Double? = nil, manual: Double? = nil) -> Prediction {
        Predictor().predict(.init(chosen: surface, observation: snap, utterance: Utterance(text: text, start: end - 1, end: end),
                                  manualChangeAt: manual, pack: pack, now: now))
    }

    func testDuplicateControlsInOneRowHold() {
        var s = RehearsalScreen(); s.duplicateInRow = true
        let p = predict("Show Alex Chen's history", s.snapshot(at: 10))
        XCTAssertEqual(p.kind, .hold); XCTAssertEqual(p.hold, .ambiguousControl)
    }

    func testTwoRecordsWithTheSameNameHold() {
        var s = RehearsalScreen(); s.records = ["Alex Chen", "Alex Chen", "Priya Shah"]; s.selected = 2
        let p = predict("Show Alex Chen's history", s.snapshot(at: 10))
        XCTAssertEqual(p.hold, .ambiguousRecord)
        XCTAssertEqual(p.candidates.count, 2)
    }

    func testRequestTooOldIsNotActedOn() {
        let p = predict("Show Alex Chen's history", RehearsalScreen().snapshot(at: 10), end: 10, now: 15)
        XCTAssertEqual(p.kind, .hold); XCTAssertEqual(p.hold, .staleRequest)
    }

    func testObservationFromWellAfterTheRequestIsNotActedOn() {
        let p = predict("Show Alex Chen's history", RehearsalScreen().snapshot(at: 13), end: 10)
        XCTAssertEqual(p.hold, .staleObservation)
    }

    func testRecordGoneInFreshObservationHolds() {
        var s = RehearsalScreen(); s.records = ["Alex Moore", "Priya Shah"]; s.selected = 0
        let p = predict("Show Alex Chen's history", s.snapshot(at: 10))
        XCTAssertEqual(p.kind, .hold); XCTAssertNotEqual(p.record, "Alex Moore")
    }

    /// Nothing stale or from the wrong window ever produces something to do.
    func testNoActionableOnStaleOrWrongInputs() {
        var cases: [Prediction] = []
        var s = RehearsalScreen()
        s.age = 5; cases.append(predict("Show Alex Chen's history", s.snapshot(at: 10)))
        s = RehearsalScreen(); s.frontmost = false; cases.append(predict("Show Alex Chen's history", s.snapshot(at: 10)))
        s = RehearsalScreen(); s.lookalike = true; cases.append(predict("Show Alex Chen's history", s.snapshot(at: 10)))
        cases.append(predict("Show Alex Chen's history", RehearsalScreen().snapshot(at: 10), manual: 9.95))
        cases.append(predict("Show Alex Chen's history", RehearsalScreen().snapshot(at: 10), now: 30))
        for p in cases { XCTAssertNotEqual(p.kind, .propose, "\(p.hold?.rawValue ?? "")") }
    }

    func testRehearsalExamplesDoWhatTheySay() {
        for e in RehearsalScreen.examples {
            let p = e.screen.predict(e.say, at: 20)
            let want: Prediction.Kind = e.expect.hasPrefix("Hold") ? .hold : e.expect.hasPrefix("Narration") ? .narration : .propose
            XCTAssertEqual(p.kind, want, "\(e.title): \(describe(p))")
            if e.expect.hasPrefix("Select") { XCTAssertEqual(p.interaction, "select", e.title) }
            if e.expect.hasPrefix("Press") { XCTAssertEqual(p.interaction, "press", e.title) }
        }
    }
}

final class ValuesTests: XCTestCase {
    // Tuesday 22 December 2026, noon
    let today = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 12))!

    func values(_ s: String) -> [String] { Values.read(s, today: today).map { "\($0.kind) \($0.value)" } }

    func testDates() {
        XCTAssertEqual(values("schedule it for the 13th of january"), ["date 2027-01-13"])
        XCTAssertEqual(values("lets do the twenty second of february"), ["date 2027-02-22"])
        XCTAssertEqual(values("make it the 28th of december"), ["date 2026-12-28"])
        XCTAssertEqual(values("on friday"), ["date 2026-12-25"])
        XCTAssertEqual(values("tomorrow"), ["date 2026-12-23"])
    }

    func testNumbersAreNotTakenFromDates() {
        XCTAssertEqual(values("open flat twelve"), ["number 12"])
        XCTAssertEqual(values("flat 12 on the 3rd of March"), ["date 2027-03-03", "number 12"])
        XCTAssertEqual(values("show this one"), [])
        XCTAssertEqual(values("twenty two people"), ["number 22"])
    }
}

final class LegacyHintTests: XCTestCase {
    /// Synthetic only: the shape of an older pack, with made-up content.
    let legacy = """
    {"id":"00000000-0000-0000-0000-000000000001","name":"Synthetic old pack","startURL":"https://example.invalid/start","version":1,
     "goals":[
      {"id":"g1","name":"Records list","phrases":["open the records","show records"],"steps":["go https://example.invalid/records","Records","wait 2s"],"guarded":false},
      {"id":"g2","name":"Send letter","phrases":["send the letter"],"steps":["css:div > button","Send","type \\"x\\" into Name"],"guarded":true,"choices":["Letter A","Letter B"]},
      {"id":"g3","name":"Shortcut","steps":["icon:pic-1"],"sameAs":"g1","backups":{"Records":["Recs"]}}
     ]}
    """.data(using: .utf8)!

    func testOldPackBecomesUntrustedHints() throws {
        let (name, hints) = try LegacyHints.parse(legacy)
        XCTAssertEqual(name, "Synthetic old pack")
        XCTAssertEqual(hints.map(\.name), ["Records list", "Send letter", "Shortcut"])
        XCTAssertEqual(hints[0].candidateControls, ["Records"])               // address and wait dropped
        XCTAssertTrue(hints[0].notes.contains { $0.contains("web address") })
        XCTAssertTrue(hints[0].notes.contains { $0.contains("proves nothing") })  // unguarded isn't safe
        XCTAssertEqual(hints[1].candidateControls, ["Send"])                  // place and typing dropped
        XCTAssertEqual(hints[1].candidateValues, ["Letter A", "Letter B"])
        XCTAssertTrue(hints[2].notes.contains { $0.contains("shortcut") })
        XCTAssertTrue(hints[2].candidateControls.isEmpty)
        for h in hints { XCTAssertFalse(h.candidateControls.contains { $0.contains("://") }) }
        // Adopted after review, it always needs confirmation
        XCTAssertEqual(hints[0].capability(control: "Records", scope: "none").effect, .unknown)
    }

    func testNotAPackIsRefused() {
        XCTAssertThrowsError(try LegacyHints.parse(Data("{\"hello\":1}".utf8)))
        XCTAssertThrowsError(try LegacyHints.parse(Data("not json".utf8)))
    }
}
