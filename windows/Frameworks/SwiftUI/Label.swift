public struct LabelStyleConfiguration {
    public let title: Text
    public let icon: Image
}

@preconcurrency @MainActor
public protocol LabelStyle {
    associatedtype Body: View
    typealias Configuration = LabelStyleConfiguration
    @ViewBuilder func makeBody(configuration: Configuration) -> Body
}

public struct Label: View {
    let configuration: LabelStyleConfiguration

    public init(_ title: String, systemImage name: String) {
        configuration = LabelStyleConfiguration(title: Text(title), icon: Image(systemName: name))
    }

    public var body: some View {
        HStack {
            configuration.icon
            configuration.title
        }
    }

    public func labelStyle<Style: LabelStyle>(_ style: Style) -> Style.Body {
        style.makeBody(configuration: configuration)
    }
}
