import AppKit
import ApplicationServices
import PassiveCore

/// A window the presenter can choose to observe.
public struct WindowChoice: Identifiable, Hashable, Sendable {
    public var id: String { "\(pid):\(number)" }
    public var pid: Int32
    public var number: Int
    public var app: String
    public var title: String?
    /// Where it was when chosen (screen points, top-left origin). Two windows with the same title are told
    /// apart by this; if the chosen one moves, observation fails closed until it is chosen again.
    public var bounds: CGRect
}

/// Read-only observation of one chosen window through the Accessibility API. It only reads attributes:
/// it has no way to press, type, focus or change anything.
@MainActor
public enum WindowObserver {
    /// Whether this app may read other apps. Never prompts: permission is the presenter's to give in
    /// System Settings › Privacy & Security › Accessibility.
    public static var trusted: Bool {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: false] as CFDictionary)
    }

    /// Visible windows of other apps (titles appear only where the system allows).
    public static func windows() -> [WindowChoice] {
        let me = ProcessInfo.processInfo.processIdentifier
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        return info.compactMap { w in
            guard let pid = w[kCGWindowOwnerPID as String] as? Int32, pid != me,
                  (w[kCGWindowLayer as String] as? Int) == 0,
                  let n = w[kCGWindowNumber as String] as? Int,
                  let b = w[kCGWindowBounds as String] as? [String: Any], let rect = CGRect(dictionaryRepresentation: b as CFDictionary) else { return nil }
            return WindowChoice(pid: pid, number: n, app: w[kCGWindowOwnerName as String] as? String ?? "App",
                                title: w[kCGWindowName as String] as? String, bounds: rect)
        }
    }

    public enum Failure: Error, Equatable { case notTrusted, appGone, windowNotFound }

    /// One snapshot of the chosen window, on the session clock. Hover can't be read this way: it's listed
    /// as missing evidence.
    /// `typedInConsole`: the request was typed into this app's console, so the console is in front; see
    /// `Identity.inFrontBehindConsole` for the only case in which the chosen window still counts as in front.
    public static func observe(_ choice: WindowChoice, at now: Double, typedInConsole: Bool = false, limit: Int = 1500) -> Result<Snapshot, Failure> {
        guard trusted else { return .failure(.notTrusted) }
        guard let app = NSRunningApplication(processIdentifier: choice.pid) else { return .failure(.appGone) }
        let axApp = AXUIElementCreateApplication(choice.pid)
        let wins: [AXUIElement] = copy(axApp, kAXWindowsAttribute) ?? []
        // The chosen window by where it is, not by title: a lookalike with the same title is another window
        let matches = wins.filter { frame($0).map { near($0, choice.bounds) } ?? false }
        guard let window = matches.first else { return .failure(.windowNotFound) }
        // Geometry isn't identity: if another window of this app sits in the same place with the same title
        // (by the system's window list, or more than one Accessibility window fits), the observation is marked uncertain
        let me = WindowFacts(pid: choice.pid, title: choice.title, bounds: [choice.bounds.minX, choice.bounds.minY, choice.bounds.width, choice.bounds.height])
        let listed = windows().map { WindowFacts(pid: $0.pid, title: $0.title, bounds: [$0.bounds.minX, $0.bounds.minY, $0.bounds.width, $0.bounds.height]) }
        var uncertain = matches.count > 1
        if case .ambiguous = Identity.match(me, among: listed) { uncertain = true }
        let focused: AXUIElement? = copy(axApp, kAXFocusedWindowAttribute)
        let focusIsChosen = focused.flatMap(frame).map { near($0, choice.bounds) } == true
        var front = app.isActive && focusIsChosen
        if !front, typedInConsole, NSRunningApplication.current.isActive {
            front = Identity.inFrontBehindConsole(frontToBack: windows().map { ($0.pid, $0.number) },
                                                  consolePid: ProcessInfo.processInfo.processIdentifier,
                                                  chosenNumber: choice.number, appFocusIsChosen: focusIsChosen)
        }
        var elements: [Element] = []
        walk(window, path: "w", row: nil, depth: 0, into: &elements, limit: limit)
        let title: String = copy(window, kAXTitleAttribute) ?? choice.title ?? ""
        let surface = SurfaceID(app: app.bundleIdentifier ?? choice.app, pid: choice.pid, window: title)
        return .success(Snapshot(surface: surface, frontmost: front, capturedAt: now, elements: elements,
                                    missing: uncertain ? ["hover", "identity"] : ["hover"], source: "accessibility"))
    }

    private static func walk(_ e: AXUIElement, path: String, row: String?, depth: Int, into out: inout [Element], limit: Int) {
        guard depth < 40, out.count < limit else { return }
        let axRole: String = copy(e, kAXRoleAttribute) ?? ""
        let role: String
        switch axRole {
        case kAXRowRole: role = "row"
        case kAXButtonRole, kAXMenuButtonRole, kAXPopUpButtonRole: role = "button"
        case kAXCellRole: role = "cell"
        case kAXStaticTextRole: role = "text"
        case "AXLink": role = "link"
        default: role = ""
        }
        var rowID = row
        if !role.isEmpty {
            let label = [copy(e, kAXTitleAttribute) as String?, copy(e, kAXDescriptionAttribute) as String?,
                         role == "text" ? copy(e, kAXValueAttribute) as String? : nil]
                .compactMap { $0 }.first { !$0.isEmpty } ?? (role == "row" ? rowText(e) : "")
            let el = Element(id: path, role: role, label: label, container: role == "row" ? nil : row,
                             selected: (copy(e, kAXSelectedAttribute) as Bool?) ?? false,
                             hovered: false,
                             focused: (copy(e, kAXFocusedAttribute) as Bool?) ?? false,
                             enabled: (copy(e, kAXEnabledAttribute) as Bool?) ?? true)
            if role == "row" { rowID = path }
            if !label.isEmpty || role == "row" { out.append(el) }
        }
        let kids: [AXUIElement] = copy(e, kAXChildrenAttribute) ?? []
        for (i, k) in kids.enumerated() { walk(k, path: path + "/\(i)", row: rowID, depth: depth + 1, into: &out, limit: limit) }
    }

    /// A row's words, from the text inside it.
    private static func rowText(_ e: AXUIElement, depth: Int = 0) -> String {
        guard depth < 6 else { return "" }
        var parts: [String] = []
        for k in (copy(e, kAXChildrenAttribute) as [AXUIElement]?) ?? [] {
            if (copy(k, kAXRoleAttribute) as String?) == kAXButtonRole { continue }
            if let v: String = copy(k, kAXValueAttribute), !v.isEmpty { parts.append(v) }
            else if let t: String = copy(k, kAXTitleAttribute), !t.isEmpty { parts.append(t) }
            else { let s = rowText(k, depth: depth + 1); if !s.isEmpty { parts.append(s) } }
        }
        return parts.joined(separator: " ")
    }

    private static func frame(_ e: AXUIElement) -> CGRect? {
        guard let p: AXValue = copy(e, kAXPositionAttribute), let s: AXValue = copy(e, kAXSizeAttribute) else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p, .cgPoint, &point), AXValueGetValue(s, .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }

    /// The same place, within a couple of points.
    static func near(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= 2 && abs(a.minY - b.minY) <= 2 && abs(a.width - b.width) <= 2 && abs(a.height - b.height) <= 2
    }

    private static func copy<T>(_ e: AXUIElement, _ attr: String) -> T? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, attr as CFString, &v) == .success, let v else { return nil }
        return v as? T
    }
}
