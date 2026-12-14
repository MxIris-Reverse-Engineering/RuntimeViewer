import SwiftUI

/// An integer setting as the `Double` a `Stepper` or `Slider` with a format takes, rounded on the way
/// back. Used by pages on every platform: the iOS family shows Indexing and Search too (proposal
/// `ios-sidebar-navigators`).
extension Binding where Value: BinaryInteger {
    var asDouble: Binding<Double> {
        Binding<Double>(
            get: { Double(self.wrappedValue) },
            set: { self.wrappedValue = Value($0.rounded()) }
        )
    }
}
