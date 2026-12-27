import Foundation

// MARK: - Observations (what an adapter saw, with where it came from and what it couldn't see)

/// The one surface the presenter chose to observe: an app's window.
public struct SurfaceID: Codable, Hashable, Sendable {
    public var app: String
    public var pid: Int32
    public var window: String
    public init(app: String, pid: Int32, window: String) { self.app = app; self.pid = pid; self.window = window }
}

/// One thing on the surface, in generic terms. Roles are platform-neutral: row, button, cell, text, link.
public struct Element: Codable, Hashable, Sendable {
    public var id: String
    public var role: String
    public var label: String
    /// The record row this element sits inside, if any (a button inside a row).
    public var container: String?
    public var selected: Bool
    public var hovered: Bool
    public var focused: Bool
    public var enabled: Bool

    public init(id: String, role: String, label: String, container: String? = nil, selected: Bool = false,
                hovered: Bool = false, focused: Bool = false, enabled: Bool = true) {
        self.id = id; self.role = role; self.label = label; self.container = container
        self.selected = selected; self.hovered = hovered; self.focused = focused; self.enabled = enabled
    }

    enum CodingKeys: String, CodingKey { case id, role, label, container, selected, hovered, focused, enabled }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        role = try c.decode(String.self, forKey: .role)
        label = try c.decode(String.self, forKey: .label)
        container = try c.decodeIfPresent(String.self, forKey: .container)
        selected = try c.decodeIfPresent(Bool.self, forKey: .selected) ?? false
        hovered = try c.decodeIfPresent(Bool.self, forKey: .hovered) ?? false
        focused = try c.decodeIfPresent(Bool.self, forKey: .focused) ?? false
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }
}

/// A scoped, read-only snapshot of one surface.
public struct Snapshot: Codable, Sendable {
    public var surface: SurfaceID
    /// Whether this surface was the frontmost window when observed.
    public var frontmost: Bool
    /// Seconds on the session clock.
    public var capturedAt: Double
    public var elements: [Element]
    /// Evidence the adapter could not provide ("hover", "selection"). Unseen is not absent.
    public var missing: [String]
    /// Which adapter produced it ("accessibility", "fixture").
    public var source: String

    public init(surface: SurfaceID, frontmost: Bool, capturedAt: Double, elements: [Element],
                missing: [String] = [], source: String) {
        self.surface = surface; self.frontmost = frontmost; self.capturedAt = capturedAt
        self.elements = elements; self.missing = missing; self.source = source
    }

    public var rows: [Element] { elements.filter { $0.role == "row" } }
}

// MARK: - Learned pack (app-specific knowledge lives here, never in the controller)

public enum Effect: String, Codable, Sendable { case none, external, unknown }

/// Something the app can do, as learned: words that ask for it, the control that does it, what it acts on.
public struct Capability: Codable, Hashable, Sendable {
    public var name: String
    public var cues: [String]
    public var control: String
    /// "record": acts on one record (needs a bound target). "none": acts on the surface.
    public var scope: String
    public var effect: Effect
    public init(name: String, cues: [String], control: String, scope: String, effect: Effect) {
        self.name = name; self.cues = cues; self.control = control; self.scope = scope; self.effect = effect
    }
}

public struct Pack: Codable, Sendable {
    public var name: String
    public var capabilities: [Capability]
    public init(name: String, capabilities: [Capability]) { self.name = name; self.capabilities = capabilities }
}

// MARK: - Speech in, prediction out

public struct Utterance: Codable, Sendable {
    public var text: String
    /// Seconds on the session clock: when the phrase started and ended.
    public var start: Double
    public var end: Double
    public init(text: String, start: Double, end: Double) { self.text = text; self.start = start; self.end = end }
}

public enum HoldReason: String, Codable, Sendable {
    case noSurface, wrongWindow, staleObservation, staleRequest, missingEvidence
    case ambiguousRecord, namedRecordNotVisible, selectionHoverConflict, noTarget
    case onlyExcluded, conflictingRequest, controlNotVisible, ambiguousControl, noPack
}

/// The next interaction the controller would propose, or why it holds. Private to the presenter's console.
public struct Prediction: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable { case propose, hold, narration }
    public var kind: Kind
    /// "select" a record row, or "press" a control.
    public var interaction: String?
    public var record: String?
    public var control: String?
    public var capability: String?
    public var hold: HoldReason?
    /// An external or unknown effect: needs the presenter's explicit confirmation for this exact attempt.
    public var requiresConfirmation: Bool
    /// Capabilities the presenter excluded ("don't send it").
    public var excluded: [String]
    /// Human-readable reasons, shown privately.
    public var notes: [String]
    /// Candidates when ambiguous.
    public var candidates: [String]
    /// Values heard (dates, numbers), normalised, for the step that needs them.
    public var values: [SpokenValue] = []

    public init(kind: Kind, interaction: String? = nil, record: String? = nil, control: String? = nil,
                capability: String? = nil, hold: HoldReason? = nil, requiresConfirmation: Bool = false,
                excluded: [String] = [], notes: [String] = [], candidates: [String] = []) {
        self.kind = kind; self.interaction = interaction; self.record = record; self.control = control
        self.capability = capability; self.hold = hold; self.requiresConfirmation = requiresConfirmation
        self.excluded = excluded; self.notes = notes; self.candidates = candidates
    }
}
