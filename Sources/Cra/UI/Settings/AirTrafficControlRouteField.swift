import SwiftUI

struct AirTrafficControlRouteField: View {
    let id: UUID
    let text: Binding<String>
    let focus: FocusState<UUID?>.Binding

    var body: some View {
        TextField("URL", text: text, prompt: Text("crabrowser.app"))
            .textFieldStyle(.roundedBorder)
            .focused(focus, equals: id)
            .frame(width: 210)
    }
}
