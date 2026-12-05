import SwiftUI

struct ImportProgressHeader: View {
    let sourceName: String
    let finished: Bool
    let hasFailures: Bool
    let c: ImportColors

    var body: some View {
        title
            .foregroundStyle(c.title)
            .frame(width: ImportMetrics.columnWidth, height: 36, alignment: .leading)
            .offset(y: ImportMetrics.titleTop)
        HStack(spacing: 8) {
            if !finished {
                ProgressView().controlSize(.small)
            }
            Text(finished ? (hasFailures ? "Some import steps failed:" : "Everything is in place.") : "Hold on while we fetch your data")
                .font(.system(size: 15)).foregroundStyle(finished ? c.body : c.loading)
        }
        .frame(height: 22)
        .offset(y: ImportMetrics.subtitleTop)
    }

    private var title: some View {
        let text = Text("\(finished ? "Imported" : "Importing") from \(sourceName)")
        #if os(macOS)
        return text.font(.system(size: 29, weight: .regular, design: .serif)).tracking(-0.6)
        #else
        return text.font(.system(size: 29, weight: .regular))
        #endif
    }
}
