// swift-tools-version:5.10
// StageHand: a macOS app that listens locally and, when you allow it, moves around one chosen
// window on spoken cues. Navigation only.
// No external packages.
import PackageDescription

let package = Package(
    name: "PassiveProof",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "PassiveProof", targets: ["PassiveProof"]),
        .executable(name: "FixtureCRM", targets: ["FixtureCRM"]),
        .executable(name: "FixtureTabs", targets: ["FixtureTabs"]),
        .executable(name: "PassiveProofStage", targets: ["PassiveProofStage"]),
    ],
    targets: [
        // Pure decision logic: no UI, no system access, no I/O beyond decoding.
        .target(name: "PassiveCore", path: "Sources/PassiveCore"),
        // System adapters: local speech preflight and read-only Accessibility observation.
        .target(name: "PassiveAdapters", dependencies: ["PassiveCore"], path: "Sources/PassiveAdapters"),
        // Synthetic screens and examples for a permission-free rehearsal.
        .target(name: "PassiveRehearsal", dependencies: ["PassiveCore"], path: "Sources/PassiveRehearsal"),
        // The stage: a sample app driven by narration, and its director.
        .target(name: "PassiveStage", dependencies: ["PassiveCore"], path: "Sources/PassiveStage"),
        // Shared SwiftUI views (rehearsal, teach, live, permissions).
        .target(name: "PassiveUI", dependencies: ["PassiveCore", "PassiveAdapters", "PassiveRehearsal"], path: "Sources/PassiveUI"),
        // The presenter console and the audience window.
        .executableTarget(
            name: "PassiveProofStage",
            dependencies: ["PassiveCore", "PassiveAdapters", "PassiveStage", "PassiveUI"],
            path: "Sources/PassiveProofStage",
            exclude: ["Info.plist"],
            resources: [.copy("sample-records.json")],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                                           "-Xlinker", "__info_plist", "-Xlinker", "Sources/PassiveProofStage/Info.plist"])]
        ),
        // The SwiftUI app. Its Info.plist (usage descriptions) is embedded so speech authorisation can work.
        .executableTarget(
            name: "PassiveProof",
            dependencies: ["PassiveCore", "PassiveAdapters", "PassiveRehearsal", "PassiveUI"],
            path: "Sources/PassiveProof",
            exclude: ["Info.plist"],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                                           "-Xlinker", "__info_plist", "-Xlinker", "Sources/PassiveProof/Info.plist"])]
        ),
        // A separate native AppKit app with synthetic records, to observe from outside.
        .executableTarget(name: "FixtureCRM", path: "Fixtures/FixtureCRM"),
        // A native app with real tabs and do-nothing Send/Delete buttons, for teaching navigation safely.
        .executableTarget(name: "FixtureTabs", path: "Fixtures/FixtureTabs"),
        .testTarget(
            name: "PassiveCoreTests",
            dependencies: ["PassiveCore", "PassiveAdapters", "PassiveRehearsal", "PassiveStage"],
            path: "Tests/PassiveCoreTests",
            resources: [.copy("Scenarios")]
        ),
    ]
)
