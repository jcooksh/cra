@propertyWrapper
public struct FocusState<Value: Hashable>: HostedStateProperty {
    private let state: State<Value>

    public init() where Value == Bool { state = State(wrappedValue: false) }
    public init<T>() where Value == T?, T: Hashable { state = State(wrappedValue: nil) }

    public var wrappedValue: Value {
        get { state.wrappedValue }
        nonmutating set { state.wrappedValue = newValue }
    }

    @propertyWrapper
    public struct Binding {
        fileprivate let state: FocusState<Value>

        public var wrappedValue: Value {
            get { state.wrappedValue }
            nonmutating set { state.wrappedValue = newValue }
        }

        public var projectedValue: Self { self }
    }

    public var projectedValue: Binding { Binding(state: self) }

    func bind(to context: HostingStateContext, key: HostingStateContext.Key) {
        state.bind(to: context, key: key)
    }
}

struct HostedFocus {
    let isFocused: () -> Bool
    let update: (Bool) -> Void

    init<Value>(binding: FocusState<Value>.Binding, equals value: Value, cleared: Value) {
        isFocused = { binding.wrappedValue == value }
        update = { focused in
            if focused {
                if binding.wrappedValue != value { binding.wrappedValue = value }
            } else if binding.wrappedValue == value {
                binding.wrappedValue = cleared
            }
        }
    }
}

public extension View {
    func focused(_ binding: FocusState<Bool>.Binding) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .focused(HostedFocus(binding: binding, equals: true, cleared: false)))
    }

    func focused<Value: Hashable>(_ binding: FocusState<Value?>.Binding, equals value: Value) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .focused(HostedFocus(binding: binding, equals: value, cleared: nil)))
    }
}
