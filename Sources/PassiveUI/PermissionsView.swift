import AppKit
import PassiveAdapters
import Security
import SwiftUI

/// Who this app is to macOS, and each permission's state with a button that asks for it.
public struct PermissionsView: View {
    public init(askFirstOnAppear: Bool) { self.askFirstOnAppear = askFirstOnAppear }
    @State private var states: [Permission: Permission.State] = [:]
    @State private var note = ""
    let askFirstOnAppear: Bool

    public var body: some View {
        Form {
            Section("This app, as macOS sees it") {
                LabeledContent("Name", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "—")
                LabeledContent("Identifier", value: Bundle.main.bundleIdentifier ?? "— (not running as an app bundle)")
                LabeledContent("Location", value: Bundle.main.bundlePath)
                LabeledContent("Signature", value: signature())
                Text("Permissions belong to this exact copy. If it is rebuilt or moved, macOS may ask again.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Permissions (each asked only when you press its button)") {
                ForEach(Permission.allCases) { p in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.rawValue).bold()
                            Text(p.purpose).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(states[p]?.rawValue ?? "…").foregroundStyle(states[p] == .allowed ? .green : .primary)
                        Button("Ask macOS…") { ask(p) }.disabled(states[p] == .allowed)
                    }
                }
                HStack {
                    Button("Check Again") { refresh() }
                    Button("Open Privacy & Security Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy")!)
                    }
                }
                if !note.isEmpty { Text(note) }
                Text("Accessibility is allowed in System Settings › Privacy & Security › Accessibility: switch on StageHand there, then press Check Again. Denied permissions can only be changed in System Settings.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            refresh()
            if askFirstOnAppear, let p = Permission.firstOutstanding { ask(p) }
        }
    }

    private func refresh() { for p in Permission.allCases { states[p] = p.state } }

    private func ask(_ p: Permission) {
        note = "macOS is asking about \(p.rawValue). You decide in its prompt."
        if p == .accessibility { note += " It opens System Settings, where you switch StageHand on." }
        p.request { Task { @MainActor in refresh() } }
        if p == .accessibility { refresh() }
    }

    private func signature() -> String {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(Bundle.main.bundleURL as CFURL, [], &code) == errSecSuccess, let code else { return "unknown" }
        var info: CFDictionary?
        SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
        let d = info as? [String: Any] ?? [:]
        let team = d[kSecCodeInfoTeamIdentifier as String] as? String
        let hash = (d[kSecCodeInfoUnique as String] as? Data)?.prefix(6).map { String(format: "%02x", $0) }.joined() ?? "?"
        return (team.map { "Team \($0)" } ?? "Ad hoc (this Mac only)") + " · code \(hash)"
    }
}
