import AppKit
import SwiftUI

/// Shows a new recovery code, the only time it is ever seen.
struct RecoveryCodeSheet: View {
    @Environment(\.theme) private var theme
    let code: String
    let replacesOld: Bool
    let keep: () -> Void
    let cancel: () -> Void

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    TextButton("Copy") { Self.copy(code) }
                } label: {
                    // Can't be selected, because an ordinary copy could reach other devices.
                    Text(code).foregroundStyle(theme.text)
                }
            } header: {
                Text("Recovery Code")
            } footer: {
                Text("Opens your ledger and backups if this Mac can't unlock them. It won't be shown again, so keep it somewhere other than this Mac."
                    + (replacesOld ? " Backups made before now still open with your old code." : ""))
            }
        }
        .themedForm()
        .font(theme.body)
        .frame(width: theme.scaled(480))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { TextButton(replacesOld ? "Cancel" : "Later", action: cancel) }
            ToolbarItem(placement: .confirmationAction) { TextButton("I've Saved It", action: keep) }
        }
    }

    /// Stays on this Mac, and asks clipboard managers not to keep it.
    private static func copy(_ code: String) {
        let clipboard = NSPasteboard.general
        clipboard.prepareForNewContents(with: .currentHostOnly)
        clipboard.setString(code, forType: .string)
        clipboard.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
    }
}
