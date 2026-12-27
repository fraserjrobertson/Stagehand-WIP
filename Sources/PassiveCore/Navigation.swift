import Foundation

// Taught navigation in one chosen window: tabs, and links whose destination stays on the same page or site.
// Pure: what's eligible, lessons, and the gates every dispatch passes. The adapter (real or mock) observes
// and presses; this file decides whether it may.

/// A navigation control seen in the target window. Only eligible ones are ever listed.
public struct NavControl: Codable, Hashable, Sendable {
    /// `press`: a named, focusable control inside a web page (web apps that draw their own buttons and
    /// tabs as plain elements). Treated like a link: prediction-only until reviewed for its exact page.
    public enum Kind: String, Codable, Sendable { case tab, link, press }
    public var kind: Kind
    public var label: String
    /// The tab group or section it belongs to, when known.
    public var group: String?
    /// For links: where it goes. Known, and on the same site or page.
    public var url: String?
    public var selected = false
    public init(kind: Kind, label: String, group: String? = nil, url: String? = nil, selected: Bool = false) {
        self.kind = kind; self.label = label; self.group = group; self.url = url; self.selected = selected
    }
    /// Same control, regardless of whether it's selected now.
    public func same(as o: NavControl) -> Bool { kind == o.kind && label == o.label && group == o.group && url == o.url }
    public var title: String {
        switch kind {
        case .tab: return "“\(label)” tab" + (group.map { " in \($0)" } ?? "")
        case .link: return "“\(label)” link"
        case .press: return "“\(label)” page control"
        }
    }
    /// Steps of this kind need the presenter's review for one exact page before they can act.
    public var needsReview: Bool { kind != .tab }
}

public enum Eligibility {
    /// Words that mean a control could change data or leave: never eligible, whatever its role.
    public static let unsafeWords = ["send", "delete", "remove", "submit", "publish", "post", "buy", "pay", "purchase", "order",
                                     "checkout", "book", "confirm", "save", "share", "upload", "sign out", "log out", "logout",
                                     "archive", "approve", "reject", "cancel", "transfer", "download", "print", "reply", "forward"]

    /// Extra words for page controls, which could be anything: never eligible.
    public static let unsafePressWords = ["create", "add", "new", "edit", "sync", "select", "selects", "reload", "scan", "unapprove",
                                          "settings", "profile", "invite", "assign", "move", "duplicate", "restore", "reset", "clear",
                                          "mark", "fail", "start", "request", "generate", "copy", "import", "export", "link"]

    /// A named, focusable control inside a web page. Eligible only with a short, safe name.
    public static func checkPress(label: String, inWebPage: Bool, enabled: Bool) -> Result<NavControl, Reason> {
        guard inWebPage else { return .failure(.button) }
        let l = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !l.isEmpty else { return .failure(.noLabel) }
        guard enabled else { return .failure(.disabled) }
        guard l.count <= 48 else { return .failure(.longLabel) }
        let lower = l.lowercased()
        if (unsafeWords + unsafePressWords).contains(where: { lower.range(of: "\\b\($0)\\b", options: .regularExpression) != nil }) { return .failure(.unsafeWord) }
        return .success(NavControl(kind: .press, label: l))
    }

    /// Decides from raw Accessibility facts. Returns the control if eligible, else the reason it isn't.
    public static func check(role: String, subrole: String?, parentRole: String?, label: String, enabled: Bool,
                             url: String?, pageURL: String?, group: String?, selected: Bool) -> Result<NavControl, Reason> {
        let l = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let isTab = (role == "AXRadioButton" && (subrole == "AXTabButton" || parentRole == "AXTabGroup")) || role == "AXTab"
        let isLink = role == "AXLink"
        guard isTab || isLink else { return .failure(role == "AXButton" ? .button : .otherRole) }
        guard !l.isEmpty else { return .failure(.noLabel) }
        guard enabled else { return .failure(.disabled) }
        let lower = l.lowercased()
        if unsafeWords.contains(where: { lower.range(of: "\\b\($0)\\b", options: .regularExpression) != nil }) { return .failure(.unsafeWord) }
        if isTab { return .success(NavControl(kind: .tab, label: l, group: group, selected: selected)) }
        guard let u = url, let dest = URL(string: u), let page = pageURL.flatMap(URL.init(string:)) else { return .failure(.unknownDestination) }
        guard ["http", "https", "file"].contains(dest.scheme ?? ""), dest.scheme == page.scheme, dest.host == page.host else { return .failure(.leavesSite) }
        guard dest.query == nil else { return .failure(.hasQuery) }
        let path = (dest.path + " " + (dest.fragment ?? "")).lowercased().replacingOccurrences(of: "/", with: " ")
            .replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
        if unsafeWords.contains(where: { path.range(of: "\\b\($0)\\b", options: .regularExpression) != nil }) { return .failure(.unsafeWord) }
        return .success(NavControl(kind: .link, label: l, group: group, url: u, selected: false))
    }

    public enum Reason: String, Codable, Sendable, CaseIterable, Error {
        case button = "Buttons aren’t eligible: they could do anything"
        case otherRole = "Not a tab or link"
        case noLabel = "No label to name it by"
        case disabled = "Disabled"
        case unsafeWord = "Its label suggests it changes or sends something"
        case unknownDestination = "Link with no known destination"
        case leavesSite = "Link leaves this site"
        case hasQuery = "Link carries parameters (could trigger an action)"
        case longLabel = "Page control with a long name (likely a whole row of content)"
    }
}

/// The window being navigated, as pinned when chosen.
public struct NavWindow: Codable, Hashable, Sendable {
    public var app: String
    public var pid: Int32
    public var number: Int
    public var bounds: [Double]
    public init(app: String, pid: Int32, number: Int, bounds: [Double]) { self.app = app; self.pid = pid; self.number = number; self.bounds = bounds }
    public func same(as o: NavWindow) -> Bool { app == o.app && pid == o.pid && number == o.number && Identity.near(bounds, o.bounds) }
}

/// One fresh look at the target window.
public struct NavSnapshot: Sendable {
    public var window: NavWindow
    public var capturedAt: Double
    /// The target app is active and its focused window is the target.
    public var targetFocused: Bool
    /// Typed in the console: the target is the window directly behind it (see Identity.inFrontBehindConsole).
    public var behindConsole: Bool
    /// Another window could be confused with it.
    public var ambiguous: Bool
    public var controls: [NavControl]
    public var texts: [String]
    public var ineligible: [Eligibility.Reason: Int]
    /// The web page's address, when the window shows one.
    public var pageURL: String?
    /// The eligible control that has keyboard focus now (in a web page, the one just clicked), when known.
    public var focused: NavControl?
    public init(window: NavWindow, capturedAt: Double, targetFocused: Bool, behindConsole: Bool = false, ambiguous: Bool = false,
                controls: [NavControl], texts: [String], ineligible: [Eligibility.Reason: Int] = [:], pageURL: String? = nil) {
        self.pageURL = pageURL
        self.window = window; self.capturedAt = capturedAt; self.targetFocused = targetFocused; self.behindConsole = behindConsole
        self.ambiguous = ambiguous; self.controls = controls; self.texts = texts; self.ineligible = ineligible
    }
    public func matches(_ c: NavControl) -> [NavControl] { controls.filter { $0.same(as: c) } }
    /// What's selected and visible: changes when someone acts by hand.
    public var state: [String] { controls.filter(\.selected).map(\.title) + texts }
}

public struct NavStep: Codable, Hashable, Sendable {
    public enum Check: Codable, Hashable, Sendable { case selected, landmark(String) }
    public var control: NavControl
    public var check: Check
    /// For links: the page it was taught on, and whether the presenter reviewed that this exact link, from
    /// this exact page, only navigates. Unreviewed links are prediction-only.
    public var source: String?
    public var reviewed = false
    public init(control: NavControl, check: Check, source: String? = nil) { self.control = control; self.check = check; self.source = source }
    public func done(in s: NavSnapshot) -> Bool {
        switch check {
        case .selected: return s.matches(control).contains { $0.selected }
        case .landmark(let t): return s.texts.contains(t)
        }
    }
    public var checkText: String { if case .landmark(let t) = check { return "“\(t)” visible" }; return "\(control.title) selected" }
}

public struct NavLesson: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var cues: [String]
    public var steps: [NavStep]
    /// The app it was taught in (bundle identifier). Lessons only apply there.
    public var app: String
    public var approved = false
    public init(id: String = UUID().uuidString, cues: [String], steps: [NavStep], app: String) {
        self.id = id; self.cues = cues; self.steps = steps; self.app = app
    }
}

public struct NavLessonBook: Codable, Sendable, Equatable {
    public var note = "Taught navigation. Revalidated in each window and session before use."
    public var lessons: [NavLesson] = []
    public init(lessons: [NavLesson] = []) { self.lessons = lessons }
}

/// The adapter: observes the pinned window, and presses one control it re-finds uniquely, by Accessibility.
/// Main thread only: Accessibility reads and the press happen there, one operation at a time.
@MainActor
public protocol NavTarget: AnyObject {
    func snapshot() -> NavSnapshot?
    /// Must re-find exactly one eligible control matching `control` in `window` and press it; false otherwise.
    func press(_ control: NavControl, in window: NavWindow) -> Bool
    /// Why the last snapshot was nil, in plain words (for the presenter).
    var unobservable: String? { get }
}
public extension NavTarget { var unobservable: String? { nil } }

@MainActor
public final class NavSession {
    public enum Decision: Equatable, Sendable { case narration(String), hold(String), plan(lesson: String, steps: [NavStep]) }

    public var enabled = false { didSet { if !enabled { disarm("Navigation mode turned off.") } } }
    public private(set) var pinned: NavWindow?
    public private(set) var lessons: [NavLesson] = []
    public private(set) var validated: Set<String> = []
    public private(set) var rehearsed = false
    public private(set) var armed = false
    public private(set) var log: [String] = []
    public var takenOver = false { didSet { if takenOver { generation += 1 } } }
    /// Bumped by anything that must stop work in flight: stop, a change by hand, a new request, taking over.
    public private(set) var generation = 0
    /// One operation at a time; a newer one makes the older stop before its next press.
    public private(set) var busy = false
    public let target: NavTarget
    public var clock: () -> Double
    public var wait: (Double) async -> Void
    public var maxAge = 1.0, timeout = 1.5, maxRequestAge = 4.0
    private var last: (String, Double)?
    private var pending: (lesson: NavLesson, said: String)?

    public init(target: NavTarget, clock: @escaping () -> Double, wait: @escaping (Double) async -> Void) {
        self.target = target; self.clock = clock; self.wait = wait
    }

    // MARK: Target and lessons

    /// Pins the window seen now. A new window means nothing is validated or armed any more.
    @discardableResult public func pin() -> String {
        disarm(nil); validated = []; rehearsed = false
        guard enabled else { return note("Turn navigation mode on first.") }
        guard let s = target.snapshot() else { pinned = nil; return note("Can’t observe that window" + (target.unobservable.map { ": \($0)" } ?? ".")) }
        guard !s.ambiguous else { pinned = nil; return note("Another window looks the same: can’t pin it.") }
        pinned = s.window
        return note("Pinned \(s.window.app). \(s.controls.count) eligible control(s).")
    }

    public func add(_ l: NavLesson) { lessons.append(l); validated.remove(l.id) }
    public func remove(_ id: String) { lessons.removeAll { $0.id == id }; validated.remove(id) }
    public func load(_ book: NavLessonBook) { disarm(nil); lessons = book.lessons; validated = []; rehearsed = false }
    public var book: NavLessonBook { NavLessonBook(lessons: lessons) }

    /// Approval is explicit, and only for lessons made of eligible navigation.
    @discardableResult public func approve(_ id: String, _ yes: Bool) -> Bool {
        guard let i = lessons.firstIndex(where: { $0.id == id }) else { return false }
        if yes, lessons[i].steps.isEmpty || lessons[i].cues.isEmpty { return false }
        lessons[i].approved = yes
        if !yes { validated.remove(id); disarm(nil) }
        return true
    }

    /// Checks approved lessons against this window now: same app, and the first step's control there exactly once.
    @discardableResult public func revalidate() -> [String: String] {
        var out: [String: String] = [:]
        validated = []
        guard let p = pinned, let s = target.snapshot(), s.window.same(as: p), !s.ambiguous else {
            disarm("Window changed: pin it again."); return [:]
        }
        for l in lessons {
            guard l.approved else { out[l.id] = "Not approved"; continue }
            guard l.app == p.app else { out[l.id] = "Taught in another app"; continue }
            guard let first = l.steps.first else { continue }
            let n = s.matches(first.control).count
            if n == 1 || first.done(in: s) { validated.insert(l.id); out[l.id] = "Ready" }
            else { out[l.id] = n == 0 ? "\(first.control.title) isn’t in this window" : "\(first.control.title) appears \(n) times" }
        }
        return out
    }

    // MARK: Hearing

    /// Reads a phrase against ready lessons. Plans only; nothing is pressed here.
    public func hear(_ raw: String) -> Decision {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = clock()
        if let (t, at) = last, t.lowercased() == text.lowercased(), now - at < 3 { return .narration("Repeat ignored.") }
        generation += 1   // a new request: whatever was in flight stops
        last = (text, now)
        if takenOver { return .narration("You have control: nothing done.") }
        let ready = lessons.filter { validated.contains($0.id) }
        let skills = ready.flatMap { l in l.cues.enumerated().map { i, c in
            Skill(id: "\(l.id)#\(i)", cue: c, steps: [], requires: [:], provides: [:], effect: .none, evidence: []) } }
        func lesson(_ skillID: String) -> NavLesson? { ready.first { $0.id == skillID.split(separator: "#").first.map(String.init) } }
        let correction = Asking.corrections.contains { text.lowercased().hasPrefix($0) }
        let ask = Asking.read(text, skills: skills, records: [])
        let wanted = Array(Set(ask.cues.compactMap { lesson($0)?.id }))
        let ruledOut = Set(ask.excluded.compactMap { lesson($0)?.id })
        if wanted.isEmpty {
            if correction && pending == nil { return .hold("A correction, but nothing to correct.") }
            if !ruledOut.isEmpty { pending = nil; return .narration("Not doing: \(ruledOut.compactMap { id in ready.first { $0.id == id }?.cues.first }.joined(separator: ", ")).") }
            return .narration("Nothing to do.")
        }
        if wanted.count > 1 { return .hold("Two lessons fit; say just one.") }
        guard let l = ready.first(where: { $0.id == wanted[0] }) else { return .narration("Nothing to do.") }
        if ruledOut.contains(l.id) { return .hold("Asked for and ruled out.") }
        pending = (l, text)
        return .plan(lesson: l.id, steps: l.steps)
    }

    /// Rehearsal: predicts, never presses. Needed once (with a plan) before arming.
    public func rehearse(_ text: String) -> String {
        // Rehearsal doesn't count towards the repeat filter (that's for speech delivering a phrase twice)
        let keep = last; defer { last = keep }
        last = nil
        switch hear(text) {
        case .plan(_, let steps):
            rehearsed = true
            return "Would: " + steps.map { "\($0.control.title), then check \($0.checkText)" }.joined(separator: " → ")
        case .hold(let w): return "Would pause: \(w)"
        case .narration(let n): return n
        }
    }

    // MARK: Arming and dispatch

    @discardableResult public func arm() -> String {
        guard enabled else { return note("Navigation mode is off.") }
        guard let p = pinned else { return note("Pin a window first.") }
        guard rehearsed else { return note("Rehearse at least one cue first.") }
        guard !validated.isEmpty else { return note("No lesson is ready in this window.") }
        guard let s = target.snapshot(), s.window.same(as: p), !s.ambiguous else { disarm(nil); return note("Window changed: pin it again.") }
        armed = true
        return note("Armed for this session in \(p.app).")
    }

    public func disarm(_ why: String?) { if armed, let why { _ = note("Disarmed: \(why)") }; armed = false }
    /// The presenter stopped: disarm.
    public func stop() { generation += 1; disarm("Stopped."); pending = nil }
    /// The presenter changed something by hand: stop anything in flight, and disarm.
    public func noteManualChange() { generation += 1; disarm("Changed by hand.") }

    /// Marks a link step as reviewed: this exact link, from this exact page, only navigates.
    @discardableResult public func review(_ lessonID: String, step: Int, _ yes: Bool) -> Bool {
        guard let i = lessons.firstIndex(where: { $0.id == lessonID }), lessons[i].steps.indices.contains(step),
              lessons[i].steps[step].control.needsReview, lessons[i].steps[step].source != nil else { return false }
        lessons[i].steps[step].reviewed = yes
        return true
    }

    /// Carries out a plan, one verified step at a time, without blocking: it waits for each check in short,
    /// cancellable sleeps. Stop, a change by hand, taking over or a new request ends it before its next press,
    /// and a late result after that is ignored. Any doubt: hold and disarm. Never retries.
    public func perform(_ steps: [NavStep], saidAt: Double, typedInConsole: Bool) async -> String {
        guard armed else { return note("Not armed: predicted only.") }
        generation += 1
        let gen = generation
        busy = true
        defer { if generation == gen { busy = false } }
        func live() -> Bool { gen == generation && armed && enabled }
        var expected: [String]?
        for (i, step) in steps.enumerated() {
            guard live() else { return note("Cancelled: nothing more was done.") }
            guard let s = target.snapshot() else { return fail("Can’t observe the window.") }
            if let why = gate(s, step, saidAt: saidAt, typedInConsole: typedInConsole) { return fail(why) }
            if let e = expected, e != s.state { return fail("Something changed by hand.") }
            // Already showing: a selected tab is real state. A landmark already visible proves nothing.
            if step.done(in: s) {
                if case .selected = step.check { expected = s.state; continue }
                return fail("Can’t confirm \(step.checkText): it was already showing before the press.")
            }
            guard target.press(step.control, in: s.window) else { return fail("Couldn’t find \(step.control.title) exactly once at the moment of pressing.") }
            var seen: NavSnapshot?
            let start = clock()
            while clock() - start <= timeout {
                await wait(0.1)
                guard live() else { return note("Cancelled: nothing more was done.") }
                if let n = target.snapshot() {
                    guard n.window.same(as: s.window) else { return fail("The window changed while navigating.") }
                    if step.done(in: n) { seen = n; break }
                }
            }
            guard let after = seen else { return fail("Didn’t see \(step.checkText) within \(timeout)s after step \(i + 1). Not retried.") }
            expected = after.state
        }
        pending = nil
        return note("Done: \(steps.last.map(\.checkText) ?? "").")
    }

    /// Every check made immediately before a press.
    func gate(_ s: NavSnapshot, _ step: NavStep, saidAt: Double, typedInConsole: Bool) -> String? {
        let now = clock()
        guard enabled, armed else { return "Not armed." }
        guard !takenOver else { return "You have control." }
        guard let p = pinned, s.window.same(as: p) else { return "Not the pinned window." }
        guard !s.ambiguous else { return "Another window looks the same." }
        guard now - saidAt <= maxRequestAge else { return "The request is too old." }
        guard now - s.capturedAt <= maxAge else { return "The observation is too old." }
        guard s.targetFocused || (typedInConsole && s.behindConsole) else { return "The window isn’t in front." }
        // A step tied to a page (any built-in or reviewed step) acts only on that page
        if step.control.kind == .tab, let src = step.source, s.pageURL != src { return "Not on the page where \(step.control.title) belongs." }
        if step.control.needsReview {
            guard step.reviewed else { return "\(step.control.kind == .link ? "Links" : "Page controls") are prediction-only until you review that \(step.control.title) only navigates." }
            guard let src = step.source, s.pageURL == src else { return "Not on the page where \(step.control.title) was reviewed." }
        }
        let n = s.matches(step.control).count
        guard n == 1 else { return n == 0 ? "\(step.control.title) isn’t visible." : "\(step.control.title) appears \(n) times." }
        return nil
    }

    private func fail(_ why: String) -> String { disarm(why); return note("Paused: \(why)") }
    @discardableResult private func note(_ s: String) -> String { log.append(s); return s }

    // MARK: Teaching helpers

    /// After the presenter pressed `control` by hand: the checks they can choose from. Selection (for a tab
    /// that's now selected) and any text that newly appeared.
    public static func checks(for control: NavControl, before: NavSnapshot, after: NavSnapshot) -> [NavStep.Check] {
        var out: [NavStep.Check] = []
        if control.kind == .tab, after.matches(control).contains(where: \.selected) { out.append(.selected) }
        let old = Set(before.texts)
        for t in after.texts where !old.contains(t) && t.count >= 3 && t.count <= 80 && !out.contains(.landmark(t)) { out.append(.landmark(t)) }
        return Array(out.prefix(12))
    }
}
