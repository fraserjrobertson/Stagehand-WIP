import Foundation
import XCTest
@testable import PassiveCore
@testable import PassiveRehearsal

final class TeachTests: XCTestCase {
    let today = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 12))!
    lazy var skills = TeachDemo.skills()
    func skill(_ cue: String) -> Skill { skills.first { $0.cue == cue }! }
    func ask(_ t: String) -> Ask { Asking.read(t, skills: skills, records: BookingsWorld.people, today: today) }
    func steps(_ p: Plan) -> [PlannedStep] { if case .steps(let s, _) = p { return s }; return [] }
    func holdReason(_ p: Plan) -> String? { if case .hold(let w) = p { return w }; return nil }

    /// Rehearse every step against the made-up app; return where it stopped.
    func rehearse(_ plan: [PlannedStep], in w: inout BookingsWorld, confirm: Bool = false) -> StepResult? {
        for s in plan { let r = Rehearser.step(s, in: &w, confirmed: confirm); if case .done = r { continue }; return r }
        return nil
    }

    func testLessonsAreGeneralisedFromOneExample() {
        let d = skill("open the details"), b = skill("book a visit"), s = skill("send it")
        XCTAssertEqual(d.steps, [Act(.choose, Slot.record), Act(.press, "Details")])
        XCTAssertEqual(d.provides, ["selected": Slot.record, "open": "details"])
        XCTAssertEqual(b.steps, [Act(.enter, "Date", value: "{date}"), Act(.press, "Book")])
        XCTAssertEqual(b.requires, ["selected": Slot.record, "open": "details"])
        XCTAssertEqual(b.provides["booking.date"], "{date}")
        XCTAssertEqual(s.effect, .external)
        XCTAssertEqual(d.effect, .none)
        for k in skills { XCTAssertEqual(k.scope, "rehearsal") }
        // Nothing of the taught record or date is left in the lesson
        let text = String(data: try! JSONEncoder().encode(skills.map { [$0.steps.description, $0.requires.description, $0.provides.description] }), encoding: .utf8)!
        for leaked in ["Alex", "Sam", "2027-01-08"] { XCTAssertFalse(text.contains(leaked), leaked) }
    }

    /// Composition, not replay: two lessons taught on other records, combined for a new record and date.
    func testComposesSeparateLessonsForANewRecord() {
        var w = BookingsWorld()
        let plan = steps(Planner.plan(ask("Book Priya Shah for Friday"), skills: skills, now: w.facts))
        XCTAssertEqual(plan.map(\.act), [Act(.choose, "Priya Shah"), Act(.press, "Details"), Act(.enter, "Date", value: "2026-12-25"), Act(.press, "Book")])
        XCTAssertEqual(Set(plan.map(\.skill)), ["open the details", "book a visit"])
        XCTAssertNil(rehearse(plan, in: &w))
        XCTAssertEqual(w.bookedFor, "Priya Shah"); XCTAssertEqual(w.bookedOn, "2026-12-25")   // checked in the app's own state
        XCTAssertNil(w.sentTo)
    }

    func testAlreadyOpenSkipsOnlyWhatIsVerified() {
        var w = BookingsWorld(); w.perform(Act(.choose, "Priya Shah")); w.perform(Act(.press, "Details"))
        XCTAssertEqual(steps(Planner.plan(ask("book Priya Shah on Monday"), skills: skills, now: w.facts)).map(\.act.kind), [.enter, .press])
        // A different record open: it must not reuse it
        XCTAssertEqual(steps(Planner.plan(ask("book Sam Okafor on Monday"), skills: skills, now: w.facts)).first?.act, Act(.choose, "Sam Okafor"))
    }

    func testFridayVersusMonday() {
        XCTAssertEqual(ask("book Priya Shah for Friday").values["date"], "2026-12-25")
        XCTAssertEqual(ask("book Priya Shah for Monday").values["date"], "2026-12-28")
    }

    func testFlat12On13January() {
        let a = ask("Book Flat 12 on 13 January")
        XCTAssertEqual(a.record, "Flat 12")
        XCTAssertEqual(a.values["date"], "2027-01-13")
        XCTAssertNil(a.values["number"])
        let p = steps(Planner.plan(a, skills: skills, now: BookingsWorld().facts))
        XCTAssertEqual(p.first?.act, Act(.choose, "Flat 12"))
        XCTAssertFalse(p.contains { $0.act.target == "Flat 21" })
    }

    func testCorrectionChangesOnlyWhatItNames() {
        let first = ask("book Priya Shah for Friday")
        let c = Asking.correct("actually Monday", pending: first, skills: skills, records: BookingsWorld.people, today: today)
        XCTAssertTrue(c.isCorrection)
        XCTAssertEqual(c.ask?.record, "Priya Shah"); XCTAssertEqual(c.ask?.values["date"], "2026-12-28")
        let r = Asking.correct("sorry, Sam Okafor", pending: c.ask, skills: skills, records: BookingsWorld.people, today: today)
        XCTAssertEqual(r.ask?.record, "Sam Okafor"); XCTAssertEqual(r.ask?.values["date"], "2026-12-28")
        // A correction with nothing to correct is not a new request
        let none = Asking.correct("actually Monday", pending: nil, skills: skills, records: BookingsWorld.people, today: today)
        XCTAssertTrue(none.isCorrection); XCTAssertNil(none.ask)
    }

    func testConflictingRequestHolds() {
        XCTAssertNotNil(holdReason(Planner.plan(ask("book Priya Shah for Friday, no, don't book it"), skills: skills, now: [:])))
        // A different thing ruled out is fine, and stays out of the plan
        let p = steps(Planner.plan(ask("book Priya Shah for Friday but don't send it"), skills: skills, now: [:]))
        XCTAssertFalse(p.isEmpty); XCTAssertFalse(p.contains { $0.act.target == "Send" })
    }

    func testProtectedSendPausesUntilConfirmed() {
        var w = BookingsWorld()
        let plan = steps(Planner.plan(ask("send it to Priya Shah"), skills: skills, now: w.facts))
        XCTAssertEqual(plan.last?.act, Act(.press, "Send")); XCTAssertEqual(plan.last?.needsConfirmation, true)
        XCTAssertEqual(plan.filter(\.needsConfirmation).count, 1)
        guard case .paused? = rehearse(plan, in: &w) else { return XCTFail("should pause before sending") }
        XCTAssertNil(w.sentTo)
        XCTAssertEqual(w.selected, "Priya Shah")   // got as far as safe
        // Send is never added just because a value was said
        XCTAssertFalse(steps(Planner.plan(ask("Priya Shah on Friday"), skills: skills, now: [:])).contains { $0.act.target == "Send" })
    }

    func testWrongRecordInTheAppPausesAndGoesNoFurther() {
        var w = BookingsWorld(); w.slipsToNextRow = true
        let plan = steps(Planner.plan(ask("Book Priya Shah for Friday"), skills: skills, now: w.facts))
        guard case .mismatch(let why)? = rehearse(plan, in: &w) else { return XCTFail("should catch the wrong record") }
        XCTAssertTrue(why.contains("Priya Shah"))
        XCTAssertNil(w.bookedFor)      // paused before booking anyone
        XCTAssertNil(w.panel)
    }

    func testUnseenOrUnclearRecordHolds() {
        XCTAssertNotNil(holdReason(Planner.plan(ask("Book Jordan Lee for Friday"), skills: skills, now: [:])))
        XCTAssertNotNil(holdReason(Planner.plan(ask("book a visit for Friday"), skills: skills, now: [:])))  // no record named or chosen
        XCTAssertNotNil(holdReason(Planner.plan(ask("book flat for Friday"), skills: skills, now: [:])))     // Flat 12 or Flat 21?
    }

    func testLessonsSaveAndLoadLocallyApartFromPacks() throws {
        var b = SkillBook(); b.skills = skills
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pp-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try b.save(to: url)
        XCTAssertEqual(SkillBook.load(from: url), b)
        XCTAssertNil(try? JSONDecoder().decode(Pack.self, from: Data(contentsOf: url)))  // not loadable as a live pack
    }
}

final class OverlappingWindowTests: XCTestCase {
    func testExactOverlapIsNotIdentity() {
        let me = WindowFacts(pid: 7, title: "Records", bounds: [100, 100, 800, 600])
        XCTAssertEqual(Identity.match(me, among: [me]), .unique(0))
        XCTAssertEqual(Identity.match(me, among: [me, me]), .ambiguous(2))
        XCTAssertEqual(Identity.match(me, among: [me, WindowFacts(pid: 8, title: "Records", bounds: [100, 100, 800, 600])]), .unique(0))
        XCTAssertEqual(Identity.match(me, among: [WindowFacts(pid: 7, title: "Records", bounds: [140, 140, 800, 600])]), .none)
    }

    func testPredictorHoldsWhenIdentityIsUncertain() {
        var s = RehearsalScreen(); s.overlappingTwin = true
        let p = s.predict("Show Alex Chen's history", at: 20)
        XCTAssertEqual(p.kind, .hold); XCTAssertEqual(p.hold, .wrongWindow)
    }
}
