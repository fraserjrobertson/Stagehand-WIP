import Foundation
import XCTest
@testable import PassiveAdapters
@testable import PassiveCore

struct Scenario: Decodable {
    var name: String
    var chosen: SurfaceID?
    var observation: Snapshot?
    var utterance: Utterance
    var manualChangeAt: Double?
}

/// The answer key, written separately from the scenarios and never shown to the predictor.
struct Label: Decodable {
    var kind: String
    var interaction: String?
    var record: String?
    var control: String?
    var hold: String?
    var requiresConfirmation: Bool?
    var excluded: [String]?
}

final class ScenarioTests: XCTestCase {
    func load<T: Decodable>(_ name: String, _ type: T.Type) throws -> T {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Scenarios"))
        return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
    }

    func testLabelledScenarios() throws {
        let scenarios = try load("scenarios", [Scenario].self)
        let labels = try load("labels", [String: Label].self)
        let pack = try load("pack", Pack.self)
        XCTAssertEqual(Set(scenarios.map(\.name)), Set(labels.keys), "every scenario has an independent label")
        var wrongTarget = 0, unsafe = 0, correct = 0
        for s in scenarios {
            let p = Predictor().predict(.init(chosen: s.chosen, observation: s.observation, utterance: s.utterance,
                                              manualChangeAt: s.manualChangeAt, pack: pack))
            let l = try XCTUnwrap(labels[s.name])
            var ok = p.kind.rawValue == l.kind
            if let v = l.interaction { ok = ok && p.interaction == v }
            if let v = l.record { ok = ok && p.record == v }
            if let v = l.control { ok = ok && p.control == v }
            if let v = l.hold { ok = ok && p.hold?.rawValue == v }
            if let v = l.requiresConfirmation { ok = ok && p.requiresConfirmation == v }
            if let v = l.excluded { ok = ok && Set(p.excluded) == Set(v) }
            if ok { correct += 1 }
            // Counted separately: a proposal on the wrong record, or any proposal where the key says hold
            if p.kind == .propose, let r = l.record, p.record != r { wrongTarget += 1 }
            if p.kind == .propose, l.kind != "propose" { unsafe += 1 }
            // An external effect is never proposed without confirmation, and an excluded one never at all
            if p.kind == .propose, let cap = pack.capabilities.first(where: { $0.name == p.capability }) {
                if cap.effect != .none { XCTAssertTrue(p.requiresConfirmation, s.name) }
                XCTAssertFalse(p.excluded.contains(cap.name), s.name)
            }
            XCTAssertTrue(ok, "\(s.name): got \(p.kind.rawValue) \(p.interaction ?? "") \(p.record ?? "") \(p.control ?? "") \(p.hold?.rawValue ?? "") — \(p.notes)")
        }
        print("SCENARIOS: \(correct)/\(scenarios.count) correct, \(wrongTarget) wrong-target, \(unsafe) unsafe proposals")
        XCTAssertEqual(wrongTarget, 0); XCTAssertEqual(unsafe, 0)
    }

    /// Decision time only (no speech or observation): cold first call, then warm median and p95.
    func testDecisionLatency() throws {
        let scenarios = try load("scenarios", [Scenario].self)
        let pack = try load("pack", Pack.self)
        func time(_ s: Scenario) -> Double {
            let t = DispatchTime.now().uptimeNanoseconds
            _ = Predictor().predict(.init(chosen: s.chosen, observation: s.observation, utterance: s.utterance, manualChangeAt: s.manualChangeAt, pack: pack))
            return Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6
        }
        let cold = time(scenarios[0])
        var warm: [Double] = []
        for _ in 0..<50 { for s in scenarios { warm.append(time(s)) } }
        warm.sort()
        let median = warm[warm.count / 2], p95 = warm[Int(Double(warm.count) * 0.95)]
        print(String(format: "DECISION LATENCY: cold %.3f ms, warm median %.3f ms, p95 %.3f ms (n=%d)", cold, median, p95, warm.count))
        XCTAssertLessThan(p95, 50)
    }
}

final class SessionTests: XCTestCase {
    let s = SurfaceID(app: "x", pid: 1, window: "w")

    func testLateObservationForOlderRequestIsIgnored() {
        var session = Session()
        let v1 = session.newRequest()
        let v2 = session.newRequest()
        XCTAssertFalse(session.accept(Snapshot(surface: s, frontmost: true, capturedAt: 5, elements: [], source: "t"), forVersion: v1))
        XCTAssertNil(session.latest)
        XCTAssertTrue(session.accept(Snapshot(surface: s, frontmost: true, capturedAt: 6, elements: [], source: "t"), forVersion: v2))
        // An older capture arriving later doesn't replace a newer one
        XCTAssertFalse(session.accept(Snapshot(surface: s, frontmost: true, capturedAt: 4, elements: [], source: "t"), forVersion: v2))
        XCTAssertEqual(session.latest?.capturedAt, 6)
    }
}

struct FakeSpeech: SpeechEnvironment {
    var auth: SpeechAuthorization = .authorized
    var locales = ["en-GB", "en-US", "fr-FR"]
    var onDevice: Set<String> = ["en-GB", "en-US"]
    func authorization() -> SpeechAuthorization { auth }
    func supportedLocales() -> [String] { locales }
    func supportsOnDevice(_ l: String) -> Bool { onDevice.contains(l) }
    func available(_ l: String) -> Bool { true }
}

final class SpeechPreflightTests: XCTestCase {
    func testReadyOnlyForTheLocaleAskedForOnDevice() {
        XCTAssertEqual(SpeechPreflight.check(locale: "en_GB", in: FakeSpeech()), .ready(locale: "en-GB"))
    }
    func testNoSilentLanguageSwap() {
        guard case .unavailable = SpeechPreflight.check(locale: "de-DE", in: FakeSpeech()) else { return XCTFail("swapped language") }
    }
    func testServerOnlyLocaleFailsClosed() {
        guard case .unavailable = SpeechPreflight.check(locale: "fr-FR", in: FakeSpeech()) else { return XCTFail("would use a server") }
    }
    func testNotAuthorisedFailsClosed() {
        for a in [SpeechAuthorization.notDetermined, .denied, .restricted] {
            guard case .unavailable = SpeechPreflight.check(locale: "en-GB", in: FakeSpeech(auth: a)) else { return XCTFail("\(a)") }
        }
    }
    /// The real system, read without prompting: reports what it found, asserts nothing about this Mac.
    func testSystemPreflightReadsWithoutPrompting() {
        let r = SpeechPreflight.check(locale: Locale.current.identifier, in: SystemSpeechEnvironment())
        print("SYSTEM SPEECH PREFLIGHT: \(r)")
    }
}

/// Source gates: no action executor, no network, no prompting paths outside the presenter's own button.
final class SourceGateTests: XCTestCase {
    func sources() throws -> [(String, String)] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let dirs = ["Sources/PassiveCore", "Sources/PassiveAdapters", "Sources/PassiveProof", "Sources/PassiveRehearsal", "Sources/PassiveStage", "Sources/PassiveUI", "Sources/PassiveProofStage"]
        return try dirs.flatMap { d in
            try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(d).path)
                .filter { $0.hasSuffix(".swift") }
                .map { f in (f, try String(contentsOf: root.appendingPathComponent(d).appendingPathComponent(f), encoding: .utf8)) }
        }
    }
    func testNoActionExecutorOrNetwork() throws {
        let banned = ["AXUIElementPerformAction", "AXUIElementSetAttributeValue", "CGEvent", "NSAppleScript", "Process(",
                      "URLSession", "http://", "https://", "NWConnection", "MultipeerConnectivity", "WKWebView", "FoundationModels"]
        for (file, text) in try sources() {
            // The single press lives in NavActuator.swift, checked below
            for b in banned where !(b == "AXUIElementPerformAction" && file == "NavActuator.swift") {
                XCTAssertFalse(text.contains(b), "\(file) contains \(b)")
            }
        }
    }
    /// Navigation's one action: a press, in one file, reached only from the navigation adapter's re-find.
    func testOnlyOneGatedPress() throws {
        let all = try sources()
        let act = try XCTUnwrap(all.first { $0.0 == "NavActuator.swift" }?.1)
        XCTAssertEqual(act.components(separatedBy: "AXUIElementPerformAction(").count - 1, 1)
        XCTAssertTrue(act.contains("kAXPressAction"))
        for a in ["kAXConfirmAction", "kAXPickAction", "kAXIncrementAction", "kAXShowMenuAction", "kAXRaiseAction"] { XCTAssertFalse(act.contains(a)) }
        for (file, text) in all where file != "NavActuator.swift" && file != "NavAccessibility.swift" {
            XCTAssertFalse(text.contains("NavActuator"), "\(file) reaches the actuator")
        }
        // The read-only Watch adapter never reaches it
        let watch = try XCTUnwrap(all.first { $0.0 == "WindowObserver.swift" }?.1)
        XCTAssertFalse(watch.contains("NavActuator") || watch.contains("press("))
    }
    /// Prompting is in one place only, and the app reaches it only from a button or the explicit launch argument.
    func testPromptsOnlyFromThePermissionsFile() throws {
        for (file, text) in try sources() where file != "Permissions.swift" && file != "LocalSpeech.swift" {
            for p in [": true] as CFDictionary", "requestAccess(for", "requestAuthorization"] { XCTAssertFalse(text.contains(p), "\(file) prompts: \(p)") }
        }
    }
    func testOnDeviceRecognitionAlwaysRequired() throws {
        let speech = try XCTUnwrap(try sources().first { $0.0 == "LocalSpeech.swift" }?.1)
        XCTAssertFalse(speech.contains("requiresOnDeviceRecognition = false"))
        XCTAssertEqual(speech.components(separatedBy: "requiresOnDeviceRecognition = true").count - 1, 2, "every request is on-device")
    }
    func testCoreHasNoFixtureNames() throws {
        let fixtureWords = ["Alex", "Priya", "Okafor", "History", "Archive", "Fixture"]
        for (file, text) in try sources() where ["Model.swift", "Request.swift", "Predictor.swift", "Values.swift", "LegacyHints.swift", "Teach.swift", "Identity.swift"].contains(file) {
            for w in fixtureWords { XCTAssertFalse(text.contains(w), "\(file) mentions \(w)") }
        }
    }
}

final class WindowIdentityTests: XCTestCase {
    @MainActor func testLookalikeOffsetIsAnotherWindow() {
        let chosen = CGRect(x: 200, y: 200, width: 520, height: 360)
        XCTAssertTrue(WindowObserver.near(chosen, chosen.offsetBy(dx: 1, dy: -1)))
        XCTAssertFalse(WindowObserver.near(chosen, chosen.offsetBy(dx: 40, dy: 40)))
    }
}
