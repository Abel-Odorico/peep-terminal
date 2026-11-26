import SwiftUI
import Combine

/// Substituto de @PState que não depende do plugin de macros SwiftUIMacros
/// (ausente nas Command Line Tools). Mesmo uso: `@PState private var x = 0` e `$x`.
final class PStateBox<Value>: ObservableObject {
    @Published var value: Value
    init(_ value: Value) { self.value = value }
}

@propertyWrapper
struct PState<Value>: DynamicProperty {
    @StateObject private var box: PStateBox<Value>

    init(wrappedValue: Value) {
        _box = StateObject(wrappedValue: PStateBox(wrappedValue))
    }

    var wrappedValue: Value {
        get { box.value }
        nonmutating set { box.value = newValue }
    }

    var projectedValue: Binding<Value> {
        let b = box
        return Binding(get: { b.value }, set: { b.value = $0 })
    }
}
