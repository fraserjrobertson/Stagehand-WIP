import AppKit
import ApplicationServices
import PassiveCore

/// Observes one pinned window by Accessibility and lists only eligible navigation controls; presses one of
/// them only through NavActuator, after re-finding it uniquely.
public final class AXNavTarget: NavTarget {
    public let choice: WindowChoice
    let clock: () -> Double
    public init(choice: WindowChoice, clock: @escaping () -> Double) { self.choice = choice; self.clock = clock }

    struct Found { var control: NavControl; var element: AXUIElement }
    public private(set) var unobservable: String?

    public func snapshot() -> NavSnapshot? {
        unobservable = nil
        guard MainActor.assumeIsolated({ WindowObserver.trusted }) else { unobservable = "Accessibility isn’t allowed for this app."; return nil }
        guard let app = NSRunningApplication(processIdentifier: choice.pid) else { unobservable = "That app has quit."; return nil }
        guard let window = window() else { return nil }
        var found: [Found] = [], texts: [String] = [], skipped: [Eligibility.Reason: Int] = [:]
        // A browser window: only the page counts. The browser's own tabs and toolbar are never targets.
        let area = webArea(window)
        let page: String? = area.flatMap { (copy($0, kAXURLAttribute) as URL?)?.absoluteString }
        walk(area ?? window, parentRole: nil, group: nil, page: page, depth: 0, found: &found, texts: &texts, skipped: &skipped)
        let me = WindowFacts(pid: choice.pid, title: choice.title, bounds: bounds(choice.bounds))
        // Called on the main thread only (the console drives it)
        let list = MainActor.assumeIsolated { WindowObserver.windows() }
        var ambiguous = false
        if case .ambiguous = Identity.match(me, among: list.map { WindowFacts(pid: $0.pid, title: $0.title, bounds: bounds($0.bounds)) }) { ambiguous = true }
        let focused: AXUIElement? = copy(AXUIElementCreateApplication(choice.pid), kAXFocusedWindowAttribute)
        let focusIsTarget = focused.flatMap(frame).map { near($0, choice.bounds) } == true
        let behind = NSRunningApplication.current.isActive && Identity.inFrontBehindConsole(
            frontToBack: list.map { ($0.pid, $0.number) }, consolePid: ProcessInfo.processInfo.processIdentifier,
            chosenNumber: choice.number, appFocusIsChosen: focusIsTarget)
        var snap = NavSnapshot(window: navWindow, capturedAt: clock(), targetFocused: app.isActive && focusIsTarget,
                               behindConsole: behind, ambiguous: ambiguous, controls: found.map(\.control),
                               texts: Array(texts.prefix(400)), ineligible: skipped, pageURL: page)
        // What was just clicked: the focused element, or the nearest eligible control around it
        if var cur: AXUIElement = copy(AXUIElementCreateApplication(choice.pid), kAXFocusedUIElementAttribute) {
            for _ in 0..<6 {
                if let m = found.first(where: { CFEqual($0.element, cur) }) { snap.focused = m.control; break }
                guard let p: AXUIElement = copy(cur, kAXParentAttribute) else { break }
                cur = p
            }
        }
        return snap
    }

    public func press(_ control: NavControl, in w: NavWindow) -> Bool {
        guard w.same(as: navWindow), let window = window() else { return false }
        var found: [Found] = [], texts: [String] = [], skipped: [Eligibility.Reason: Int] = [:]
        let area = webArea(window)
        walk(area ?? window, parentRole: nil, group: nil, page: area.flatMap { (copy($0, kAXURLAttribute) as URL?)?.absoluteString },
             depth: 0, found: &found, texts: &texts, skipped: &skipped)
        let m = found.filter { $0.control.same(as: control) }
        guard m.count == 1 else { return false }
        return NavActuator.press(m[0].element)
    }

    public var navWindow: NavWindow {
        NavWindow(app: NSRunningApplication(processIdentifier: choice.pid)?.bundleIdentifier ?? choice.app,
                  pid: choice.pid, number: choice.number, bounds: bounds(choice.bounds))
    }

    // MARK: Reading

    private func window() -> AXUIElement? {
        let app = AXUIElementCreateApplication(choice.pid)
        let wins: [AXUIElement] = copy(app, kAXWindowsAttribute) ?? []
        // The same window can be listed more than once: count each element once (CFEqual). Distinct
        // windows at the same place still hold: geometry isn't identity.
        var m: [AXUIElement] = []
        for w in wins where frame(w).map({ near($0, choice.bounds) }) ?? false && !m.contains(where: { CFEqual($0, w) }) { m.append(w) }
        if m.count == 1 { return m[0] }
        // Browsers also list minimised windows and dialogs at the same place: the one chosen is the visible
        // standard window. Narrow to that only if it leaves exactly one.
        if m.count > 1 {
            let std = m.filter { (copy($0, kAXSubroleAttribute) as String?) == "AXStandardWindow" && (copy($0, kAXMinimizedAttribute) as Bool?) != true }
            if std.count == 1 { return std[0] }
        }
        let at = "\(Int(choice.bounds.minX)),\(Int(choice.bounds.minY)) \(Int(choice.bounds.width))×\(Int(choice.bounds.height))"
        let seen = wins.map { w -> String in
            let r = frame(w).map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))×\(Int($0.height))" } ?? "no frame"
            return "\((copy(w, kAXRoleAttribute) as String?) ?? "?")/\((copy(w, kAXSubroleAttribute) as String?) ?? "-") at \(r)"
        }
        unobservable = "\(m.count) of the app’s \(wins.count) Accessibility window(s) are at \(at) [\(seen.joined(separator: "; "))]."
        return nil
    }

    private func webArea(_ e: AXUIElement, depth: Int = 0) -> AXUIElement? {
        if (copy(e, kAXRoleAttribute) as String?) == "AXWebArea" { return e }
        guard depth < 12 else { return nil }
        for c in (copy(e, kAXChildrenAttribute) as [AXUIElement]?) ?? [] { if let a = webArea(c, depth: depth + 1) { return a } }
        return nil
    }

    private func walk(_ e: AXUIElement, parentRole: String?, group: String?, page: String?, depth: Int,
                      found: inout [Found], texts: inout [String], skipped: inout [Eligibility.Reason: Int]) {
        guard depth < 40, found.count + texts.count < 3000 else { return }
        let role: String = copy(e, kAXRoleAttribute) ?? ""
        let label = [kAXTitleAttribute, kAXDescriptionAttribute].lazy.compactMap { self.copy(e, $0) as String? }.first { !$0.isEmpty }
            ?? (role == "AXLink" || role == "AXRadioButton" ? self.childText(e) : "")
        var g = group
        if role == "AXTabGroup" {
            g = [kAXTitleAttribute, kAXDescriptionAttribute].lazy.compactMap { self.copy(e, $0) as String? }.first { !$0.isEmpty } ?? group
        }
        if role == "AXStaticText" || role == "AXHeading" {
            let v: String = copy(e, kAXValueAttribute) ?? label
            if !v.isEmpty { texts.append(v) }
        } else if ["AXRadioButton", "AXTab", "AXLink", "AXButton"].contains(role) {
            let sub: String? = copy(e, kAXSubroleAttribute)
            let enabled: Bool = copy(e, kAXEnabledAttribute) ?? true
            let sel = ((copy(e, kAXValueAttribute) as NSNumber?)?.intValue ?? 0) == 1 || (copy(e, kAXSelectedAttribute) as Bool?) == true
            let url = (copy(e, kAXURLAttribute) as URL?)?.absoluteString
            // A named button inside a web page is judged as a page control
            if role == "AXButton", page != nil {
                switch Eligibility.checkPress(label: label, inWebPage: true, enabled: enabled) {
                case .success(let c): found.append(Found(control: c, element: e))
                case .failure(let r): skipped[r, default: 0] += 1
                }
            } else {
            switch Eligibility.check(role: role, subrole: sub, parentRole: parentRole, label: label, enabled: enabled,
                                     url: url, pageURL: page, group: g, selected: sel) {
            case .success(let c): found.append(Found(control: c, element: e))
            case .failure(let r): skipped[r, default: 0] += 1
            }
            }
            if role == "AXLink" { return }
        } else if page != nil, role == "AXGroup", focusable(e) {
            // Web apps that draw their own controls: a focusable element named by its text
            let name = label.isEmpty ? firstText(e, depth: 0) : label
            let enabled: Bool = copy(e, kAXEnabledAttribute) ?? true
            switch Eligibility.checkPress(label: name, inWebPage: true, enabled: enabled) {
            case .success(let c): found.append(Found(control: c, element: e))
            case .failure(let r): skipped[r, default: 0] += 1
            }
        }
        for c in (copy(e, kAXChildrenAttribute) as [AXUIElement]?) ?? [] {
            walk(c, parentRole: role, group: g, page: page, depth: depth + 1, found: &found, texts: &texts, skipped: &skipped)
        }
    }

    /// Can take keyboard focus (in a web page: tabindex, the mark of a control drawn by the page).
    private func focusable(_ e: AXUIElement) -> Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(e, kAXFocusedAttribute as CFString, &settable) == .success && settable.boolValue
    }
    /// The first text inside, a few levels down: how a page control is named on screen.
    private func firstText(_ e: AXUIElement, depth: Int) -> String {
        guard depth < 4 else { return "" }
        for c in (copy(e, kAXChildrenAttribute) as [AXUIElement]?) ?? [] {
            let r: String = copy(c, kAXRoleAttribute) ?? ""
            if r == "AXStaticText", let v: String = copy(c, kAXValueAttribute), !v.trimmingCharacters(in: .whitespaces).isEmpty { return v }
            let t = firstText(c, depth: depth + 1)
            if !t.isEmpty { return t }
        }
        return ""
    }

    private func childText(_ e: AXUIElement) -> String {
        for c in (copy(e, kAXChildrenAttribute) as [AXUIElement]?) ?? [] {
            if let v: String = copy(c, kAXValueAttribute), !v.isEmpty { return v }
        }
        return ""
    }

    private func bounds(_ r: CGRect) -> [Double] { [r.minX, r.minY, r.width, r.height] }
    private func near(_ a: CGRect, _ b: CGRect) -> Bool { abs(a.minX - b.minX) <= 2 && abs(a.minY - b.minY) <= 2 && abs(a.width - b.width) <= 2 && abs(a.height - b.height) <= 2 }
    private func frame(_ e: AXUIElement) -> CGRect? {
        guard let p: AXValue = copy(e, kAXPositionAttribute), let s: AXValue = copy(e, kAXSizeAttribute) else { return nil }
        var pt = CGPoint.zero, sz = CGSize.zero
        AXValueGetValue(p, .cgPoint, &pt); AXValueGetValue(s, .cgSize, &sz)
        return CGRect(origin: pt, size: sz)
    }
    private func copy<T>(_ e: AXUIElement, _ attr: String) -> T? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, attr as CFString, &v) == .success else { return nil }
        return v as? T
    }
}
