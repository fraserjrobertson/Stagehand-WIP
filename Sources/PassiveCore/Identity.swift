import Foundation

/// Which on-screen window is the one the presenter chose. Position and size alone aren't identity: two windows
/// of one app can sit exactly on top of each other with the same title. When more than one fits, it's uncertain.
public enum WindowMatch: Equatable, Sendable { case unique(Int), none, ambiguous(Int) }

public struct WindowFacts: Equatable, Sendable {
    public var pid: Int32
    public var title: String?
    public var bounds: [Double]   // x, y, width, height
    public init(pid: Int32, title: String?, bounds: [Double]) { self.pid = pid; self.title = title; self.bounds = bounds }
}

public enum Identity {
    public static func near(_ a: [Double], _ b: [Double], tolerance: Double = 2) -> Bool {
        a.count == 4 && b.count == 4 && zip(a, b).allSatisfy { abs($0 - $1) <= tolerance }
    }

    /// Typing in the presenter's own console makes the console the active app. Only then, the chosen window
    /// still counts as in front if it is the topmost window of any other app (the one directly behind the
    /// console), it's the very window chosen (by its number, pinned when chosen), and its app's focused window
    /// is that window. Anything else (another window behind, a switched window, an ambiguous one) is not in front.
    public static func inFrontBehindConsole(frontToBack: [(pid: Int32, number: Int)], consolePid: Int32,
                                            chosenNumber: Int, appFocusIsChosen: Bool) -> Bool {
        guard appFocusIsChosen, let top = frontToBack.first(where: { $0.pid != consolePid }) else { return false }
        return top.number == chosenNumber
    }

    /// Candidates that fit the chosen window: same app process, same title, same place and size.
    public static func match(_ chosen: WindowFacts, among candidates: [WindowFacts]) -> WindowMatch {
        let fits = candidates.indices.filter { i in
            let c = candidates[i]
            return c.pid == chosen.pid && c.title == chosen.title && near(c.bounds, chosen.bounds)
        }
        switch fits.count { case 0: return .none; case 1: return .unique(fits[0]); default: return .ambiguous(fits.count) }
    }
}
