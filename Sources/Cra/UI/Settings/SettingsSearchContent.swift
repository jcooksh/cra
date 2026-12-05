import SwiftUI

/// Picks the search pane's empty state or its live result rows.
struct SettingsSearchContent<Results: View>: View {
    let query: String
    let hasResults: Bool
    private let results: () -> Results

    init(query: String, hasResults: Bool, @ViewBuilder results: @escaping () -> Results) {
        self.query = query
        self.hasResults = hasResults
        self.results = results
    }

    var body: some View {
        Group {
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                hint("Type what you’re looking for: a setting, a switch or a tab.")
            } else if !hasResults {
                hint("No settings match “\(query)”.")
            } else {
                results()
            }
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, 40)
    }
}
