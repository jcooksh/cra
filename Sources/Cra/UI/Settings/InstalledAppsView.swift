import SwiftUI

/// Settings ▸ Links ▸ Apps…: the sites installed as apps with File ▸ Install Page as App… (Discussion #470), each with
/// Open and Remove. Not in Arc. Removing one takes its window, its Dock icon and its launcher in Applications ▸ Cra Apps.
struct InstalledAppsView: View {
    @Environment(SidebarStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    private var installed: InstalledApps { InstalledApps.shared }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Apps").font(.system(size: 13, weight: .bold))
                    Text(summary)
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .light)).frame(width: 32, height: 32)
                        #if !os(Windows)
                        .contentShape(Rectangle())
                        #endif
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Close")
                .accessibilityLabel("Close")
                .keyboardShortcut(.cancelAction)
                .padding(.leading, 24)
            }
            .frame(height: 76)
            .padding(.top, 8)
            Divider()
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(installed.apps) { app in row(app) }
                }
                .padding(.vertical, 20)
                .padding(.leading, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .overlay {
                if installed.apps.isEmpty {
                    Text(emptyMessage)
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 300)
                }
            }
            .frame(maxHeight: .infinity)
            Divider()
            Text(profileMessage)
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 14)
        }
        .padding(.horizontal, 24)
        .frame(width: 508, height: 440)
        .onAppear { installed.reload(store: store) }
    }

    private var summary: String {
        #if os(Windows)
        "Sites you installed as apps, each with its own window."
        #else
        "Sites you installed as apps, each with its own window and Dock icon."
        #endif
    }

    private var emptyMessage: String {
        #if os(Windows)
        "Use File ▸ Install Page as App… on any site to give it a window of its own."
        #else
        "Use File ▸ Install Page as App… on any site to give it a window and Dock icon of its own."
        #endif
    }

    private var profileMessage: String {
        #if os(Windows)
        "Apps open on the profile you installed them from, so you stay signed in."
        #else
        "Apps open on the profile you installed them from, so you stay signed in. Their launchers are in Applications ▸ Cra Apps."
        #endif
    }

    private func row(_ app: InstalledApps.App) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(app.app.name).font(.system(size: 13))
                Text(URL(string: app.app.startURL)?.host ?? app.app.startURL).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("Open") { installed.open(app) }
            Button { installed.remove(app) } label: {
                Image(systemName: "minus.circle.fill").font(.system(size: 13))
                    #if os(Windows)
                    .foregroundStyle(.secondary)
                    #else
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.background, .secondary)
                    #endif
            }
            .buttonStyle(.plain)
            .help("Remove the app")
            .accessibilityLabel("Remove")
        }
        .padding(.trailing, 8)
    }
}
