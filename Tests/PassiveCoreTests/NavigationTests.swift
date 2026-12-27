import XCTest
@testable import PassiveCore

/// A synthetic window with tabs: its own state, focus and identity, and a log of presses. No real app.
final class MockTabs: NavTarget {
    var window = NavWindow(app: "local.fixture.tabs", pid: 42, number: 7, bounds: [100, 100, 640, 420])
    var tabs = ["Overview", "History", "Visits", "Letter"]
    var selected = "Overview"
    var focused = true, behind = false, ambiguous = false
    var duplicateHistory = false
    var ignorePresses = false
    var age = 0.0
    var presses: [String] = []
    var t: Double = 100
    var links: [NavControl] = []
    var linkLanding: [String: String] = [:]
    var landed: String?
    var pageURL: String? = "file:///f/tabs.html"
    /// Simulates the presenter acting by hand: after pressing `after`, change the tab once `countdown` looks have passed.
    var meddle: (after: String, countdown: Int, to: String)?
    var meddling: (Int, String)?

    func snapshot() -> NavSnapshot? {
        if let (n, to) = meddling { if n == 0 { selected = to; meddling = nil } else { meddling = (n - 1, to) } }
        var cs = tabs.map { NavControl(kind: .tab, label: $0, group: "Record", selected: $0 == selected) }
        if duplicateHistory { cs.append(NavControl(kind: .tab, label: "History", group: "Record")) }
        cs += links
        var texts = ["\(selected) for Alex Chen"]
        if let l = landed { texts.append(l) }
        return NavSnapshot(window: window, capturedAt: t - age, targetFocused: focused, behindConsole: behind, ambiguous: ambiguous,
                           controls: cs, texts: texts, ineligible: [.button: 2], pageURL: pageURL)
    }
    private func snapshotQuiet() -> NavSnapshot { let m = meddling; defer { meddling = m }; meddling = nil; return snapshot()! }
    func press(_ c: NavControl, in w: NavWindow) -> Bool {
        guard w.same(as: window), snapshotQuiet().matches(c).count == 1 else { return false }
        presses.append(c.label)
        if let m = meddle, m.after == c.label { meddling = (m.countdown, m.to); meddle = nil }
        if ignorePresses { return true }
        if c.kind == .tab { selected = c.label } else { landed = linkLanding[c.label] }
        return true
    }
}

@MainActor
final class NavigationTests: XCTestCase {
    var mock = MockTabs()
    var s: NavSession!
    /// Runs during each wait: lets a test act while an outcome is pending.
    var onWait: (() -> Void)?

    override func setUp() {
        mock = MockTabs()
        s = NavSession(target: mock, clock: { [unowned self] in mock.t }, wait: { [unowned self] d in mock.t += d; onWait?() })
    }
    func tab(_ l: String) -> NavControl { NavControl(kind: .tab, label: l, group: "Record") }
    func lesson(_ cues: [String], _ tabs: [String]) -> NavLesson {
        NavLesson(cues: cues, steps: tabs.map { NavStep(control: tab($0), check: .selected) }, app: mock.window.app)
    }
    /// Turn on, pin, teach and approve the usual lessons, rehearse, arm.
    func ready(arm: Bool = true) {
        s.enabled = true; s.pin()
        let h = lesson(["here's their history", "past activity"], ["History"]), v = lesson(["schedule a visit"], ["Visits"])
        s.add(h); s.add(v); s.approve(h.id, true); s.approve(v.id, true); s.revalidate()
        _ = s.rehearse("here's their history")
        if arm { XCTAssertTrue(s.arm().hasPrefix("Armed"), s.log.last ?? "") }
    }
    func say(_ text: String, typed: Bool = false) async -> String {
        mock.t += 5
        if case .plan(_, let steps) = s.hear(text) { return await s.perform(steps, saidAt: mock.t, typedInConsole: typed) }
        return "\(s.hear(text + " "))"
    }

    // MARK: Eligibility

    func testEligibility() {
        func chk(_ role: String, _ label: String, sub: String? = nil, parent: String? = nil, url: String? = nil, page: String? = nil, enabled: Bool = true) -> Eligibility.Reason? {
            if case .failure(let r) = Eligibility.check(role: role, subrole: sub, parentRole: parent, label: label, enabled: enabled, url: url, pageURL: page, group: nil, selected: false) { return r }
            return nil
        }
        XCTAssertNil(chk("AXRadioButton", "History", sub: "AXTabButton"))
        XCTAssertNil(chk("AXRadioButton", "Visits", parent: "AXTabGroup"))
        XCTAssertEqual(chk("AXButton", "History"), .button)
        XCTAssertEqual(chk("AXRadioButton", "Send letter", sub: "AXTabButton"), .unsafeWord)
        XCTAssertEqual(chk("AXRadioButton", "Delete", sub: "AXTabButton"), .unsafeWord)
        XCTAssertEqual(chk("AXRadioButton", "History", sub: "AXTabButton", enabled: false), .disabled)
        XCTAssertEqual(chk("AXRadioButton", "Option A"), .otherRole)   // a plain radio button isn't a tab
        XCTAssertEqual(chk("AXRadioButton", "  ", sub: "AXTabButton"), .noLabel)
        let page = "file:///fixtures/tabs.html"
        XCTAssertNil(chk("AXLink", "Jump to notes", url: "file:///fixtures/tabs.html#notes", page: page))
        XCTAssertEqual(chk("AXLink", "Elsewhere", url: "https://example.invalid/x", page: page), .leavesSite)
        XCTAssertEqual(chk("AXLink", "Notes", url: nil, page: page), .unknownDestination)
        XCTAssertEqual(chk("AXLink", "Go", url: "https://a.invalid/p?send=1", page: "https://a.invalid/"), .hasQuery)
        XCTAssertEqual(chk("AXLink", "Buy now", url: "https://a.invalid/buy", page: "https://a.invalid/"), .unsafeWord)
    }

    // MARK: Gates before arming

    func testOffByDefaultAndPredictsBeforeArming() async {
        XCTAssertFalse(s.enabled)
        XCTAssertEqual(s.pin(), "Turn navigation mode on first.")
        ready(arm: false)
        let said1 = await say("here's their history")
        XCTAssertEqual(said1, "Not armed: predicted only.")
        XCTAssertTrue(mock.presses.isEmpty)
    }

    func testArmingNeedsApprovalRehearsalAndThisWindow() {
        s.enabled = true; s.pin()
        let h = lesson(["history"], ["History"]); s.add(h)
        XCTAssertEqual(s.arm(), "Rehearse at least one cue first.")
        XCTAssertEqual(s.rehearse("history"), "Nothing to do.")       // unapproved lessons aren't used
        s.approve(h.id, true); s.revalidate()
        XCTAssertTrue(s.rehearse("history").hasPrefix("Would:"))
        XCTAssertTrue(s.arm().hasPrefix("Armed"))
        // A lesson from another app is never ready here
        var other = lesson(["visits"], ["Visits"]); other.app = "local.other"; s.add(other); s.approve(other.id, true)
        XCTAssertEqual(s.revalidate()[other.id], "Taught in another app")
    }

    func testSavedLessonsNeedRevalidationInANewSession() throws {
        ready()
        let data = try JSONEncoder().encode(s.book)
        setUp()
        s.enabled = true; s.pin()
        s.load(try JSONDecoder().decode(NavLessonBook.self, from: data))
        XCTAssertTrue(s.validated.isEmpty); XCTAssertFalse(s.armed)
        mock.tabs = ["Overview", "Visits"]       // History gone in this window
        let r = s.revalidate()
        XCTAssertEqual(r.values.filter { $0 == "Ready" }.count, 1)
        XCTAssertTrue(r.values.contains { $0.contains("isn’t in this window") })
    }

    // MARK: Positive

    func testArmedSwitchesTabAndVerifies() async {
        ready()
        let said2 = await say("Here's their history")
        XCTAssertEqual(said2, "Done: “History” tab in Record selected.")
        XCTAssertEqual(mock.presses, ["History"]); XCTAssertEqual(mock.selected, "History")
        let said3 = await say("past activity")
        XCTAssertEqual(said3, "Done: “History” tab in Record selected.")   // second cue, already there
        XCTAssertEqual(mock.presses, ["History"])                                       // no press needed
    }

    func testOrderedPathAndSameSiteLink() async {
        s.enabled = true; s.pin()
        mock.links = [NavControl(kind: .link, label: "Jump to notes", url: "file:///f/tabs.html#notes")]
        mock.linkLanding = ["Jump to notes": "Notes"]
        let path = NavLesson(cues: ["show the notes"], steps: [NavStep(control: tab("Letter"), check: .selected),
                                                              NavStep(control: mock.links[0], check: .landmark("Notes"), source: "file:///f/tabs.html")], app: mock.window.app)
        s.add(path); s.approve(path.id, true); s.review(path.id, step: 1, true); s.revalidate(); _ = s.rehearse("show the notes"); s.arm()
        let said4 = await say("let's show the notes")
        XCTAssertTrue(said4.hasPrefix("Done"))
        XCTAssertEqual(mock.presses, ["Letter", "Jump to notes"])
    }

    func testTypedInConsoleWithTargetDirectlyBehind() async {
        ready(); mock.focused = false; mock.behind = true
        let said5 = await say("here's their history", typed: true)
        XCTAssertTrue(said5.hasPrefix("Done"))
    }

    // MARK: Negative: every one pauses, disarms, and presses nothing more

    func assertHeld(_ out: String, presses: Int = 0, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(out.hasPrefix("Paused") || out.hasPrefix("Not armed"), out, file: file, line: line)
        XCTAssertFalse(s.armed, file: file, line: line)
        XCTAssertEqual(mock.presses.count, presses, file: file, line: line)
    }

    func testWrongOrSwitchedWindow() async { ready(); mock.window.number = 8; assertHeld(await say("here's their history")) }
    func testMovedWindow() async { ready(); mock.window.bounds = [300, 100, 640, 420]; assertHeld(await say("here's their history")) }
    func testAmbiguousWindow() async { ready(); mock.ambiguous = true; assertHeld(await say("here's their history")) }
    func testLostFocus() async { ready(); mock.focused = false; assertHeld(await say("here's their history")) }
    func testSpeechDoesNotGetConsoleAllowance() async { ready(); mock.focused = false; mock.behind = true; assertHeld(await say("here's their history", typed: false)) }
    func testStaleObservation() async { ready(); mock.age = 3; assertHeld(await say("here's their history")) }
    func testDuplicateControl() async { ready(); mock.duplicateHistory = true; assertHeld(await say("here's their history")) }
    func testControlGone() async { ready(); mock.tabs = ["Overview", "Visits"]; assertHeld(await say("here's their history")) }
    func testNoOutcomeIsNotRetried() async {
        ready(); mock.ignorePresses = true
        let out = await say("here's their history")
        assertHeld(out, presses: 1)
        XCTAssertTrue(out.contains("Not retried"), out)
    }
    func testStaleRequest() async {
        ready()
        mock.t += 5
        guard case .plan(_, let steps) = s.hear("here's their history") else { return XCTFail() }
        mock.t += 10
        let r = await s.perform(steps, saidAt: mock.t - 10, typedInConsole: false); assertHeld(r)
    }
    func testManualChangeBetweenSteps() async {
        s.enabled = true; s.pin()
        let path = lesson(["the full tour"], ["History", "Visits"]); s.add(path); s.approve(path.id, true); s.revalidate()
        _ = s.rehearse("the full tour"); s.arm()
        // The presenter clicks Letter by hand just after the first step is verified
        mock.meddle = (after: "History", countdown: 1, to: "Letter")
        let out = await say("the full tour")
        XCTAssertTrue(out.contains("changed by hand"), out)
        assertHeld(out, presses: 1)
        XCTAssertEqual(mock.selected, "Letter")
    }
    func testTakeOverAndStop() async {
        ready(); s.takenOver = true; mock.t += 5
        XCTAssertEqual(s.hear("here's their history"), .narration("You have control: nothing done."))
        s.takenOver = false; s.stop(); XCTAssertFalse(s.armed)
        assertHeld(await say("schedule a visit"))
    }
    func testTurningOffDisarms() async { ready(); s.enabled = false;
    let said6 = await say("schedule a visit")
    XCTAssertFalse(s.armed); assertHeld(said6) }

    // MARK: Language

    func testNegationCorrectionDuplicatesAndUnknown() {
        ready()
        if case .narration(let n) = s.hear("we won't look at past activity") { XCTAssertTrue(n.hasPrefix("Not doing"), n) } else { XCTFail() }
        mock.t += 5
        if case .hold = s.hear("actually nothing") {} else { XCTFail("a correction with nothing pending should hold") }
        mock.t += 5
        guard case .plan(let a, _) = s.hear("let's schedule a visit") else { return XCTFail() }
        mock.t += 1
        XCTAssertEqual(s.hear("let's schedule a visit"), .narration("Repeat ignored."))
        mock.t += 5
        guard case .plan(let b, _) = s.hear("actually, here's their history") else { return XCTFail() }
        XCTAssertNotEqual(a, b)
        mock.t += 5
        XCTAssertEqual(s.hear("this page explains the policy"), .narration("Nothing to do."))
        XCTAssertTrue(mock.presses.isEmpty)
    }

    func testTeachingChecksComeFromWhatChanged() {
        let before = mock.snapshot()!
        mock.selected = "History"
        let checks = NavSession.checks(for: tab("History"), before: before, after: mock.snapshot()!)
        XCTAssertEqual(checks.first, .selected)
        XCTAssertTrue(checks.contains(.landmark("History for Alex Chen")))
    }
}

/// The outcome arrives late (after several waits). Anything that should stop the operation must stop it,
/// and a late positive result must not count.
@MainActor
final class NavigationCancellationTests: XCTestCase {
    var mock = MockTabs()
    var s: NavSession!
    var onWait: (() -> Void)?
    var waits = 0

    override func setUp() {
        mock = MockTabs(); waits = 0
        s = NavSession(target: mock, clock: { [unowned self] in mock.t }, wait: { [unowned self] d in mock.t += d; waits += 1; onWait?(); await Task.yield() })
        s.enabled = true; s.pin()
        let tour = NavLesson(cues: ["the full tour"], steps: ["History", "Visits", "Letter"].map { NavStep(control: NavControl(kind: .tab, label: $0, group: "Record"), check: .selected) }, app: mock.window.app)
        let h = NavLesson(cues: ["here's their history"], steps: [NavStep(control: NavControl(kind: .tab, label: "History", group: "Record"), check: .selected)], app: mock.window.app)
        s.add(tour); s.add(h); s.approve(tour.id, true); s.approve(h.id, true); s.revalidate()
        _ = s.rehearse("the full tour"); s.arm()
        // Presses take effect only after 3 waits (a slow app)
        mock.ignorePresses = true
    }
    /// Applies the last press after `n` waits, like a slow app catching up.
    func lateApply(after n: Int, also: (() -> Void)? = nil) {
        onWait = { [unowned self] in
            if waits == n, let last = mock.presses.last { mock.selected = last }
            also?()
        }
    }
    func plan(_ text: String) -> [NavStep] {
        mock.t += 5
        guard case .plan(_, let steps) = s.hear(text) else { XCTFail("no plan"); return [] }
        return steps
    }

    func testSlowAppStillSucceedsWithoutBlocking() async {
        lateApply(after: 3)
        onWait = { [unowned self] in if waits % 3 == 0, let l = mock.presses.last { mock.selected = l } }
        let r = await s.perform(plan("the full tour"), saidAt: mock.t, typedInConsole: false)
        XCTAssertTrue(r.hasPrefix("Done"), r)
        XCTAssertEqual(mock.presses, ["History", "Visits", "Letter"])
    }

    func testStopDuringWaitEndsEverythingEvenIfResultArrivesLate() async {
        lateApply(after: 2, also: { [unowned self] in if waits == 1 { s.stop() } })
        let r = await s.perform(plan("the full tour"), saidAt: mock.t, typedInConsole: false)
        XCTAssertTrue(r.hasPrefix("Cancelled"), r)
        XCTAssertEqual(mock.presses, ["History"])          // nothing after the stop
        XCTAssertFalse(s.armed)
        XCTAssertFalse(s.log.contains { $0.hasPrefix("Done") })
    }

    func testManualChangeDuringWaitEndsEverything() async {
        lateApply(after: 2, also: { [unowned self] in if waits == 1 { s.noteManualChange() } })
        let r = await s.perform(plan("the full tour"), saidAt: mock.t, typedInConsole: false)
        XCTAssertTrue(r.hasPrefix("Cancelled"), r)
        XCTAssertEqual(mock.presses, ["History"]); XCTAssertFalse(s.armed)
    }

    func testRevisedRequestSupersedesTheOldOne() async {
        // While the tour waits on its first step, a new request arrives
        lateApply(after: 2, also: { [unowned self] in if waits == 1 { mock.t += 5; _ = s.hear("here's their history") } })
        let r = await s.perform(plan("the full tour"), saidAt: mock.t, typedInConsole: false)
        XCTAssertTrue(r.hasPrefix("Cancelled"), r)
        XCTAssertEqual(mock.presses, ["History"])          // Visits and Letter never pressed
        XCTAssertTrue(s.armed)                             // a revision isn't a doubt: still armed for the new one
    }

    func testTakingOverDuringWaitEndsEverything() async {
        lateApply(after: 2, also: { [unowned self] in if waits == 1 { s.takenOver = true } })
        let r = await s.perform(plan("the full tour"), saidAt: mock.t, typedInConsole: false)
        XCTAssertTrue(r.hasPrefix("Cancelled"), r); XCTAssertEqual(mock.presses, ["History"])
    }

    func testNewerOperationWinsSingleFlight() async {
        mock.ignorePresses = false
        var newer: Task<String, Never>?
        // While the tour waits on its first step, a second operation starts and runs to completion
        onWait = { [unowned self] in
            if waits == 1, newer == nil {
                newer = Task { @MainActor in await self.s.perform(self.plan("here's their history"), saidAt: self.mock.t, typedInConsole: false) }
            }
        }
        let older = await s.perform(plan("the full tour"), saidAt: mock.t, typedInConsole: false)
        let r2 = await newer?.value ?? ""
        XCTAssertTrue(older.hasPrefix("Cancelled"), older)
        XCTAssertTrue(r2.hasPrefix("Done"), r2)
        XCTAssertEqual(mock.presses, ["History"])     // the tour's later steps never pressed
    }

    func testLandmarkAlreadyShowingIsNotSuccess() async {
        mock.ignorePresses = false
        let l = NavLesson(cues: ["the overview heading"], steps: [NavStep(control: NavControl(kind: .tab, label: "Overview", group: "Record"),
                                                                         check: .landmark("Overview for Alex Chen"))], app: mock.window.app)
        s.add(l); s.approve(l.id, true); s.revalidate(); s.arm()
        mock.t += 5
        guard case .plan(_, let steps) = s.hear("the overview heading") else { return XCTFail() }
        let r = await s.perform(steps, saidAt: mock.t, typedInConsole: false)
        XCTAssertTrue(r.contains("already showing"), r)
        XCTAssertTrue(mock.presses.isEmpty)
    }

    func testLinksArePredictionOnlyUntilReviewedForThatPage() async {
        mock.ignorePresses = false
        let link = NavControl(kind: .link, label: "Jump to notes", url: "file:///f/tabs.html#notes")
        mock.links = [link]; mock.linkLanding = ["Jump to notes": "Notes"]
        let l = NavLesson(cues: ["show the notes"], steps: [NavStep(control: link, check: .landmark("Notes"), source: "file:///f/tabs.html")], app: mock.window.app)
        s.add(l); s.approve(l.id, true); s.revalidate(); s.arm()
        mock.t += 5
        guard case .plan(_, let steps) = s.hear("show the notes") else { return XCTFail() }
        var r = await s.perform(steps, saidAt: mock.t, typedInConsole: false)
        XCTAssertTrue(r.contains("prediction-only"), r); XCTAssertTrue(mock.presses.isEmpty)
        // Reviewed, but the window is on another page now
        s.review(l.id, step: 0, true); s.arm()
        mock.pageURL = "file:///f/other.html"
        mock.t += 5
        guard case .plan(_, let steps2) = s.hear("show the notes") else { return XCTFail() }
        r = await s.perform(steps2, saidAt: mock.t, typedInConsole: false)
        XCTAssertTrue(r.contains("Not on the page"), r); XCTAssertTrue(mock.presses.isEmpty)
        // Reviewed and on the right page: it navigates and checks the landmark appeared
        mock.pageURL = "file:///f/tabs.html"; s.arm()
        mock.t += 5
        guard case .plan(_, let steps3) = s.hear("show the notes") else { return XCTFail() }
        r = await s.perform(steps3, saidAt: mock.t, typedInConsole: false)
        XCTAssertTrue(r.hasPrefix("Done"), r); XCTAssertEqual(mock.presses, ["Jump to notes"])
    }

    /// Web apps that draw their own controls (React Native Web, for example): page controls, named by their text.
    func testPageControlEligibilityByName() {
        for ok in ["Dashboard", "Saved Projects", "Upcoming Visits", "Unit 9", "Messages", "Information", "Summary",
                   "Front Doors", "Approved", "(Demo) Sample Building", "Close drawer", "Open sidebar"] {
            guard case .success(let c) = Eligibility.checkPress(label: ok, inWebPage: true, enabled: true) else { XCTFail(ok); continue }
            XCTAssertEqual(c.kind, .press); XCTAssertTrue(c.needsReview)
        }
        for no in ["Send", "Submit Assessment", "Create Door Survey", "Add Existing", "Add Contact", "Selects row", "Unapprove Assessment",
                   "Download Properties", "Reload messages", "Sync", "New Page", "Settings", "Profile, Sam Taylor", "Cancel",
                   "Download Approved PDF", "Copy Link", "Delete door", "Find by QR scan", "Start the survey", "Mark as failed", ""] {
            if case .success = Eligibility.checkPress(label: no, inWebPage: true, enabled: true) { XCTFail(no) }
        }
        // Outside a web page, a button is still never eligible; a disabled or very long one isn't either
        if case .success = Eligibility.checkPress(label: "Dashboard", inWebPage: false, enabled: true) { XCTFail() }
        if case .success = Eligibility.checkPress(label: "Dashboard", inWebPage: true, enabled: false) { XCTFail() }
        if case .success = Eligibility.checkPress(label: String(repeating: "Flat 1 row content ", count: 4), inWebPage: true, enabled: true) { XCTFail() }
    }

    func testPageControlsArePredictionOnlyUntilReviewedAndMustShowAChange() async {
        mock.ignorePresses = false
        let dash = NavControl(kind: .press, label: "Dashboard")
        mock.links = [dash]; mock.linkLanding = ["Dashboard": "68 Projects"]
        let l = NavLesson(cues: ["let's open the dashboard"], steps: [NavStep(control: dash, check: .landmark("68 Projects"), source: "file:///f/tabs.html")], app: mock.window.app)
        s.enabled = true; s.pin()
        s.add(l); s.approve(l.id, true); s.revalidate(); _ = s.rehearse("let's open the dashboard"); s.arm()
        mock.t += 5
        guard case .plan(_, let steps) = s.hear("let's open the dashboard") else { return XCTFail() }
        var r = await s.perform(steps, saidAt: mock.t, typedInConsole: false)
        XCTAssertTrue(r.contains("prediction-only"), r); XCTAssertTrue(mock.presses.isEmpty)
        // Reviewed: presses it and confirms the landmark appeared
        XCTAssertTrue(s.review(l.id, step: 0, true)); s.arm()
        mock.t += 5
        guard case .plan(_, let steps2) = s.hear("let's open the dashboard") else { return XCTFail() }
        r = await s.perform(steps2, saidAt: mock.t, typedInConsole: false)
        XCTAssertTrue(r.hasPrefix("Done"), r); XCTAssertEqual(mock.presses, ["Dashboard"])
        // Pressed but nothing new appeared: pause, never retried
        mock.landed = nil; mock.linkLanding = [:]; s.arm()
        mock.t += 5
        guard case .plan(_, let steps3) = s.hear("let's open the dashboard") else { return XCTFail() }
        r = await s.perform(steps3, saidAt: mock.t, typedInConsole: false)
        XCTAssertTrue(r.hasPrefix("Paused"), r); XCTAssertEqual(mock.presses, ["Dashboard", "Dashboard"])
    }

    func testEffectfulLinkPathsAreNeverEligible() {
        for u in ["https://a.invalid/messages/send", "https://a.invalid/item/42/delete", "https://a.invalid/account/logout", "https://a.invalid/p#publish"] {
            if case .success = Eligibility.check(role: "AXLink", subrole: nil, parentRole: nil, label: "Continue", enabled: true, url: u,
                                                 pageURL: "https://a.invalid/home", group: nil, selected: false) { XCTFail(u) }
        }
    }
}
