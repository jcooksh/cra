import SwiftUI

enum DialogExplanation {
    static func pinnedURL(color: Color) -> some View {
        Text("This is what opens first when you click this tab or its favicon.")
            .font(.system(size: 14))
            .lineSpacing(0.8)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: 304, height: 35, alignment: .topLeading)
    }

    static func profileSpaces(color: Color) -> some View {
        Text("These Spaces will start fresh in your brand new Profile — so you’ll have to log back in to websites, re-save your passwords, add extensions, etc. You can always switch back to your previous Profile though if you forgot something!")
            .font(.system(size: 14))
            .lineSpacing(0.7)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: 375.5, alignment: .leading)
    }
}
