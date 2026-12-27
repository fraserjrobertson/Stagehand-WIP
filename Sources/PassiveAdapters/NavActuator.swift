import ApplicationServices

/// The only place StageHand acts on another app: the Accessibility "press" of one element that
/// NavAccessibility has just re-found, uniquely, as an eligible tab or same-site link in the pinned window.
/// Nothing else here: no typing, no clicks at positions, no setting values.
enum NavActuator {
    static func press(_ element: AXUIElement) -> Bool {
        AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
    }
}
