import Foundation
import PassiveCore

/// Every cue, typed or spoken, goes to exactly one place: the sample, or (when navigation mode is on) the
/// presenter's own window. Never both.
public enum CueRoute: Equatable, Sendable { case sample, navigate }
public struct CueRouter {
    public var navigationOn: () -> Bool
    public var toSample: (String) -> Void
    public var toNavigate: (String, Bool) -> Void
    public init(navigationOn: @escaping () -> Bool, toSample: @escaping (String) -> Void, toNavigate: @escaping (String, Bool) -> Void) {
        self.navigationOn = navigationOn; self.toSample = toSample; self.toNavigate = toNavigate
    }
    public var route: CueRoute { navigationOn() ? .navigate : .sample }
    public func send(_ text: String, typed: Bool) {
        switch route { case .navigate: toNavigate(text, typed); case .sample: toSample(text) }
    }
}

/// A made-up window with tabs, inside this app, for checking the Navigate controls without touching any
/// other app. Its "press" only changes its own state.
public final class SyntheticNavTarget: NavTarget {
    public var tabs = ["Overview", "History", "Visits", "Letter"]
    public var selected = "Overview"
    public let window = NavWindow(app: "local.passiveproof.synthetic", pid: 0, number: 0, bounds: [0, 0, 640, 420])
    let clock: () -> Double
    public init(clock: @escaping () -> Double) { self.clock = clock }
    public func snapshot() -> NavSnapshot? {
        NavSnapshot(window: window, capturedAt: clock(), targetFocused: true, behindConsole: true,
                    controls: tabs.map { NavControl(kind: .tab, label: $0, group: "Record", selected: $0 == selected) },
                    texts: ["\(selected) for Alex Chen"], ineligible: [.button: 2, .unsafeWord: 1])
    }
    public func press(_ c: NavControl, in w: NavWindow) -> Bool {
        guard w.same(as: window), c.kind == .tab, tabs.contains(c.label) else { return false }
        selected = c.label; return true
    }
}
