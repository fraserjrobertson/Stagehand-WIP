import AppKit
import PassiveAdapters
import PassiveCore
import PassiveRehearsal
import PassiveUI
import SwiftUI
import UniformTypeIdentifiers

@main
struct PassiveProofApp: App {
    init() { NSApplication.shared.setActivationPolicy(.regular) }
    var body: some Scene {
        WindowGroup("StageHand") { RootView().frame(minWidth: 640, minHeight: 680) }
    }
}

struct RootView: View {
    /// `--permissions` opens on the Permissions tab; `--ask-first-permission` also asks for the first one not yet allowed.
    private let args = ProcessInfo.processInfo.arguments
    @State private var tab = ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("--permissions") || $0 == "--ask-first-permission" } ? 3 : 0
    var body: some View {
        TabView(selection: $tab) {
            RehearsalView().tabItem { Text("Rehearsal") }.tag(0)
            TeachView().tabItem { Text("Teach & Plan") }.tag(1)
            LiveView().tabItem { Text("Live (opt-in)") }.tag(2)
            PermissionsView(askFirstOnAppear: args.contains("--ask-first-permission")).tabItem { Text("Permissions") }.tag(3)
        }
        .padding(.top, 4)
    }
}

