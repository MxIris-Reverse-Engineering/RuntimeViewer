#if os(macOS)

import AppKit
import UIFoundation

extension FrameworkToolbox where Base: NSView {
    /// AppKitPlus's `NSView (Appearance).backgroundColor`, reached through key-value coding because
    /// the category header is framework-internal.
    ///
    /// For plain views only, such as `BaseViewController.containerView`: a `LayerBackedView` takes its
    /// own `backgroundColor`, and its renderer rewrites the layer's background on every `updateLayer`,
    /// so a colour set this way does not stay. The leading underscore is deliberate: while this was an
    /// `NSView` extension called `backgroundColor`, an unqualified `backgroundColor` inside a
    /// `LayerBackedView` subclass resolved to it instead of to the renderer's property.
    public var _backgroundColor: NSColor? {
        set { base.setValue(newValue, forKey: "backgroundColor") }
        get { base.value(forKey: "backgroundColor") as? NSColor }
    }
}

#endif
