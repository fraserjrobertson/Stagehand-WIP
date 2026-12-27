import Foundation
import XCTest
@testable import PassiveCore
@testable import PassiveStage

final class StageTests: XCTestCase {
    // Tuesday 22 December 2026
    static let today = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 12))!
    var clock = StageTests.today
    func pack(_ names: [String]? = nil) throws -> StagePack {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "sample-records", withExtension: "json", subdirectory: "Scenarios"))
        var p = try StagePack.load(Data(contentsOf: url))
        if let names { p.sample.records = names.map { StagePack.Record(name: $0) } + [StagePack.Record(name: "Sam Okafor")] }
        return p
    }
    func director(_ p: StagePack) -> StageDirector {
        StageDirector(pack: p, today: { [unowned self] in clock })
    }
    /// Say something and play what it planned.
    @discardableResult func say(_ d: StageDirector, _ s: String) -> (String, [StageDirector.Outcome]) {
        clock += 5
        let decision = d.hear(s); return (decision, d.runAll())
    }

    func testTheDemoScript() throws {
        let d = director(try pack())
        say(d, "Let's look at Alex Chen")
        XCTAssertEqual(d.world.selected, "Alex Chen"); XCTAssertEqual(d.world.tab, "Overview")
        say(d, "Here's their history")
        XCTAssertEqual(d.world.tab, "History")
        let (v, o) = say(d, "Let's schedule a visit for Friday")
        XCTAssertEqual(d.world.tab, "Visits", "\(v) \(o)"); XCTAssertEqual(d.world.form["Date"], "2026-12-25")
        let (c, _) = say(d, "Actually Monday")
        XCTAssertTrue(c.hasPrefix("Corrected"), c)
        XCTAssertEqual(d.world.form["Date"], "2026-12-28"); XCTAssertEqual(d.world.selected, "Alex Chen")
        let (p, _) = say(d, "We could send it, but let's just see the preview")
        XCTAssertFalse(p.contains("Send"), p)
        XCTAssertEqual(d.world.tab, "Letter"); XCTAssertEqual(d.world.shown["preview"], "Alex Chen")
        XCTAssertTrue(d.world.refused.isEmpty); XCTAssertTrue(d.world.effects.isEmpty)
    }

    func testLessonsKeepProtectedActionsProtected() throws {
        let s = director(try pack()).skills
        XCTAssertTrue(s.filter { $0.cue == "send it" || $0.cue == "book it" }.allSatisfy { $0.effect == .external })
        XCTAssertTrue(s.filter { $0.cue == "preview" || $0.cue == "history" }.allSatisfy { $0.effect == .none })
    }

    /// Ordered stop: everything up to the protected step plays, in order; the protected step never does.
    func testSendStopsAtPreviewInOrder() throws {
        let d = director(try pack())
        let (_, steps) = say(d, "Send the letter to Priya Shah")
        XCTAssertEqual(steps.prefix(3), [.did("open Priya Shah"), .did("Letter"), .did("Preview")])
        guard case .stopped(let why)? = steps.last else { return XCTFail("should stop") }
        XCTAssertTrue(why.contains("Send"))
        XCTAssertEqual(d.world.shown["preview"], "Priya Shah")
        XCTAssertTrue(d.world.effects.isEmpty); XCTAssertTrue(d.queue.isEmpty)
        say(d, "book it"); XCTAssertTrue(d.world.effects.isEmpty)
    }

    func testArbitraryNames() throws {
        let made = ["Ngozi Abara", "Tomasz Wiśniewski", "Mei-Ling Ho", "Oluwaseun Bakare", "Ines Duarte"]
        let d = director(try pack(made))
        for n in made { say(d, "let's look at \(n)"); XCTAssertEqual(d.world.selected, n, n) }
        say(d, "Here's their history"); XCTAssertEqual(d.world.tab, "History")
        XCTAssertEqual(d.world.selected, "Ines Duarte")
        // A name not in the sample: pause, nothing changes
        let (h, _) = say(d, "Let's look at Jordan Lee")
        XCTAssertTrue(h.hasPrefix("Pause"), h); XCTAssertEqual(d.world.selected, "Ines Duarte")
    }

    func testSharedFirstNameAsks() throws {
        let d = director(try pack())
        say(d, "let's look at Priya Shah")
        let (h, _) = say(d, "Let's look at Alex")
        XCTAssertTrue(h.contains("Alex Chen") && h.contains("Alex Moore"), h)
        XCTAssertEqual(d.world.selected, "Priya Shah")
    }

    func testNarrationAndNegation() throws {
        let d = director(try pack())
        say(d, "Let's look at Alex Chen")
        XCTAssertEqual(say(d, "This is where the team keeps everything").0, "Narration: nothing to do.")
        let (n, _) = say(d, "We won't look at the history today")
        XCTAssertTrue(n.hasPrefix("Not doing"), n)
        XCTAssertEqual(d.world.tab, "Overview")
        XCTAssertNotEqual(d.world.tab, "Letter")
        let (m, _) = say(d, "Let's not send it")
        XCTAssertTrue(m.hasPrefix("Not doing"), m)
    }

    func testRepeatedPartialSpeech() throws {
        let d = director(try pack())
        say(d, "Let's look at Alex Chen")
        // Recogniser delivers the same final phrase twice, close together
        clock += 1; d.hear("Here's their history"); clock += 1
        XCTAssertEqual(d.hear("here's their history"), "Repeat ignored.")
        _ = d.runAll(); XCTAssertEqual(d.world.tab, "History")
        // Saying it again later is harmless: already showing
        XCTAssertEqual(say(d, "Here's their history").0, "Already showing that. (“history” is already done here.)")
        // A partial with only a shared first name never guesses
        XCTAssertTrue(say(d, "Let's look at Alex").0.hasPrefix("Pause"))
    }

    func testCorrections() throws {
        let d = director(try pack())
        XCTAssertTrue(say(d, "Actually Monday").0.contains("nothing to correct"))
        say(d, "Let's look at Sam Okafor"); say(d, "Let's schedule a visit for Friday")
        say(d, "sorry, Priya Shah")
        XCTAssertEqual(d.world.selected, "Priya Shah"); XCTAssertEqual(d.world.form["Date"], "2026-12-25")
        XCTAssertEqual(d.world.tab, "Visits")
    }

    func testManualInterruptionDropsQueue() throws {
        let d = director(try pack())
        clock += 5; d.hear("Send the letter to Priya Shah")
        XCTAssertEqual(d.step(), .did("open Priya Shah"))
        d.manual(Act(.choose, "Sam Okafor"))
        XCTAssertTrue(d.queue.isEmpty); XCTAssertEqual(d.step(), .idle)
        XCTAssertEqual(d.world.selected, "Sam Okafor"); XCTAssertNil(d.world.shown["preview"])
        // Taking over: narration drives nothing
        d.takenOver = true
        XCTAssertEqual(say(d, "Let's look at Alex Chen").0, "You have control: nothing done.")
        XCTAssertEqual(d.world.selected, "Sam Okafor")
        d.takenOver = false
    }

    func testPauseBackReset() throws {
        let d = director(try pack())
        say(d, "Let's look at Alex Chen")
        clock += 5; d.hear("Here's their history"); d.paused = true
        XCTAssertEqual(d.step(), .idle); XCTAssertEqual(d.world.tab, "Overview")
        d.paused = false; XCTAssertEqual(d.step(), .did("History"))
        d.back(); XCTAssertEqual(d.world.tab, "Overview")
        d.reset(); XCTAssertNil(d.world.selected); XCTAssertFalse(d.canGoBack)
    }

    func testSampleRefusesProtectedButtonsByHand() throws {
        var w = SampleWorld(try pack())
        w.perform(Act(.choose, "Alex Chen")); w.perform(Act(.press, "Letter")); w.perform(Act(.press, "Send"))
        XCTAssertEqual(w.refused, ["Send"]); XCTAssertTrue(w.effects.isEmpty)
    }
}

final class ConsoleTypingFocusTests: XCTestCase {
    let me: Int32 = 100
    func testOnlyThePinnedWindowDirectlyBehindTheConsoleCounts() {
        XCTAssertTrue(Identity.inFrontBehindConsole(frontToBack: [(100, 1), (7, 42), (8, 50)], consolePid: me, chosenNumber: 42, appFocusIsChosen: true))
        // Another app's window is between the console and the chosen one
        XCTAssertFalse(Identity.inFrontBehindConsole(frontToBack: [(100, 1), (8, 50), (7, 42)], consolePid: me, chosenNumber: 42, appFocusIsChosen: true))
        // Same app, but another of its windows was switched to
        XCTAssertFalse(Identity.inFrontBehindConsole(frontToBack: [(100, 1), (7, 43), (7, 42)], consolePid: me, chosenNumber: 42, appFocusIsChosen: false))
        XCTAssertFalse(Identity.inFrontBehindConsole(frontToBack: [(100, 1), (7, 42)], consolePid: me, chosenNumber: 42, appFocusIsChosen: false))
        XCTAssertFalse(Identity.inFrontBehindConsole(frontToBack: [(100, 1)], consolePid: me, chosenNumber: 42, appFocusIsChosen: true))
    }

    func testMissingPackIsExplicit() {
        let s = SurfaceID(app: "x", pid: 1, window: "w")
        let snap = Snapshot(surface: s, frontmost: true, capturedAt: 10, elements: [], missing: [], source: "test")
        let p = Predictor().predict(.init(chosen: s, observation: snap, utterance: Utterance(text: "Show Alex Chen's history", start: 9, end: 10),
                                          manualChangeAt: nil, pack: Pack(name: "none", capabilities: []), now: 10))
        XCTAssertEqual(p.hold, .noPack)
    }
}

final class CueRoutingTests: XCTestCase {
    func testEachCueGoesToExactlyOnePlace() {
        var on = false, sample: [String] = [], nav: [(String, Bool)] = []
        let r = CueRouter(navigationOn: { on }, toSample: { sample.append($0) }, toNavigate: { nav.append(($0, $1)) })
        r.send("Here's their history", typed: true)
        on = true
        r.send("Here's their history", typed: false)
        XCTAssertEqual(sample, ["Here's their history"])
        XCTAssertEqual(nav.count, 1); XCTAssertEqual(nav.first?.1, false)   // speech keeps its "not typed" flag
    }
}
