import SwiftUI

struct AdvancedSettingsActions: View {
    let openURL: (String) -> Void
    let resetTranslatedSitePrompts: () -> Void
    let exportData: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            Button("More Settings…") { openURL("chrome://settings") }
            ResetTranslatedSitesButton(reset: resetTranslatedSitePrompts)
            Spacer(minLength: 0)
            // Arc 1.176's Export Data, at the row's trailing edge (GitHub #1200).
            Button("Export Data") { exportData() }
        }
        .padding(.top, 14)
    }
}

struct AdvancedUpdateCheck: View {
    let isAvailable: Bool
    let summary: String
    let checkForUpdates: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button("Check for Updates…") { checkForUpdates() }
                .disabled(!isAvailable)
            Text(summary).foregroundStyle(.secondary)
        }
    }
}
