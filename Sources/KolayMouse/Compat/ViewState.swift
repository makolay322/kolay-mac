import SwiftUI

/// SwiftUI's `@State` is a macro in current SDKs and its plugin ships only with
/// Xcode, not with the Command Line Tools. This wrapper replaces it and stores
/// its value in the underlying `SwiftUI.State` type.
@propertyWrapper
struct ViewState<Value>: DynamicProperty {
    private var storage: SwiftUI.State<Value>

    init(wrappedValue: Value) { storage = SwiftUI.State(initialValue: wrappedValue) }
    init(initialValue: Value) { storage = SwiftUI.State(initialValue: initialValue) }
    init() where Value: ExpressibleByNilLiteral { storage = SwiftUI.State(initialValue: nil) }

    var wrappedValue: Value {
        get { storage.wrappedValue }
        nonmutating set { storage.wrappedValue = newValue }
    }

    var projectedValue: Binding<Value> { storage.projectedValue }
}
