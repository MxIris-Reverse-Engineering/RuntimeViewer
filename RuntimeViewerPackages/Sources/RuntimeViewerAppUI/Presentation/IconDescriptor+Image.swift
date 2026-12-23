import Foundation
import Dependencies
import RuntimeViewerAppCore
import RuntimeViewerCommunication
import RuntimeViewerEngineManagement
#if os(macOS)
import AppKit
import RuntimeViewerUI
#else
import UIKit
#endif

extension IconDescriptor {
    /// The icon as an image, drawn the first time it is asked for and the same image every time after:
    /// a view that compares the images it was given redraws only when they differ.
    @MainActor
    public var image: NSUIImage {
        switch self {
        case .systemSymbol(let symbol):
            IconDescriptorImageCache.image(for: self) { symbol.image }
        case .imageKind(let kind):
            kind.icon
        case .glyph(let glyph):
            RuntimeObjectIcon.image(for: glyph)
        case .findResultSymbol(let symbol):
            IconDescriptorImageCache.image(for: self) { symbol.image }
        case .runtimeEngine(let engineID):
            Self.runtimeEngineImage(engineID: engineID)
        }
    }

    /// The icon in a list whose icons are all `size` points — the Find navigator's 16, the Inspector's
    /// References tab's 14: a glyph is drawn at that size, any other icon as `image` draws it, the symbols
    /// keeping their own size inside the frame.
    @MainActor
    public func image(size: CGFloat) -> NSUIImage {
        guard case .glyph(var glyph) = self else { return image }
        glyph.size = size
        return RuntimeObjectIcon.image(for: glyph)
    }

    @MainActor
    private static func runtimeEngineImage(engineID: String) -> NSUIImage {
        #if os(macOS)
        @Dependency(\.runtimeEngineIconProvider) var runtimeEngineIconProvider
        return runtimeEngineIconProvider.icon(forEngineID: engineID)
        #else
        // The symbol for the engine's kind of source, drawn once per symbol; an engine the manager no
        // longer holds keeps a generic app.
        @Dependency(\.runtimeEngineManager) var runtimeEngineManager
        let symbol: SystemSymbol = if let engine = runtimeEngineManager.runtimeEngines.first(where: { $0.engineID == engineID }) {
            RuntimeEngineSymbol.symbol(
                forSource: engine.source,
                hostIdentifier: engine.hostInfo.hostID,
                operatingSystemVersion: engine.hostInfo.metadata.osVersion,
                modelIdentifier: engine.hostInfo.metadata.modelIdentifier,
                localHostIdentifier: RuntimeNetworkBonjour.localInstanceID,
                localDeviceSymbol: localDeviceSymbol
            )
        } else {
            .appDashed
        }
        return IconDescriptor.systemSymbol(symbol).image
        #endif
    }

    #if !os(macOS)
    /// The device the app runs on.
    @MainActor
    private static var localDeviceSymbol: SystemSymbol {
        #if os(visionOS)
        return .visionpro
        #else
        return UIDevice.current.userInterfaceIdiom == .pad ? .ipad : .iphone
        #endif
    }
    #endif
}

#if os(macOS)
extension IconDescriptor {
    /// The icon at the start of a line of text — an Open Quickly result's path — as Xcode 27.2 puts a
    /// path's first icon in its text (`_IDEAppendIconToAttributedString`, IDEKit 0x2A971C;
    /// `/Volumes/RE/Xcode/27.2-27B52/README.md`, "Open Quickly results row" §6): a symbol, such as the
    /// glyph of an engine's machine, at its own proportions with `symbolConfiguration` applied over
    /// its own configuration, so that it keeps its palette; any other icon — an app's, a file's, an
    /// object's — in a square of `pictureSide` points, Xcode's attachment's layout size.
    @MainActor
    public func inlineImage(symbolConfiguration: NSImage.SymbolConfiguration, pictureSide: CGFloat) -> NSImage {
        let icon: ToolbarPopoverPicker.Icon
        if case .runtimeEngine(let engineID) = self {
            @Dependency(\.runtimeEngineIconProvider) var runtimeEngineIconProvider
            icon = runtimeEngineIconProvider.sourcePickerIcon(forEngineID: engineID)
        } else {
            icon = .image(image(size: pictureSide))
        }
        return Self.inlineImage(for: icon, symbolConfiguration: symbolConfiguration, pictureSide: pictureSide)
    }

    /// `icon` at the start of a line of text: a symbol configured, a picture in the square.
    static func inlineImage(for icon: ToolbarPopoverPicker.Icon, symbolConfiguration: NSImage.SymbolConfiguration, pictureSide: CGFloat) -> NSImage {
        switch icon {
        case .symbol(let symbol):
            // `withSymbolConfiguration(_:)` replaces the configuration rather than adding to it, so
            // this one is applied over the symbol's own first, as the runtime source picker does.
            return symbol.withSymbolConfiguration(symbol.symbolConfiguration.applying(symbolConfiguration)) ?? symbol
        case .image(let picture):
            // A copy: the picture may be shared, and its size is what the view lays it out at.
            let sizedPicture = (picture.copy() as? NSImage) ?? picture
            sizedPicture.size = NSSize(width: pictureSide, height: pictureSide)
            return sizedPicture
        }
    }
}
#endif

extension FindResultSymbol {
    /// The symbol, at the size and weight the Find navigator draws it at.
    var image: NSUIImage {
        #if os(macOS)
        switch self {
        case .match: SystemSymbol.textAlignleft.image(pointSize: 13, weight: .regular)
        case .unresolved: SystemSymbol.questionmarkSquare.image(pointSize: 13, weight: .regular)
        case .disclosure(isExpanded: false): SystemSymbol.chevronRight.image(pointSize: 10, weight: .semibold)
        case .disclosure(isExpanded: true): SystemSymbol.chevronDown.image(pointSize: 10, weight: .semibold)
        case .recursiveCall: SystemSymbol.arrowTriangle2Circlepath.image(pointSize: 12, weight: .regular)
        case .loading: SystemSymbol.hourglass.image(pointSize: 12, weight: .regular)
        case .failure: SystemSymbol.exclamationmarkTriangle.image(pointSize: 12, weight: .regular)
        }
        #else
        switch self {
        case .match: SystemSymbol.textAlignleft.image
        case .unresolved: SystemSymbol.questionmarkSquare.image
        case .disclosure(isExpanded: false): SystemSymbol.chevronRight.image
        case .disclosure(isExpanded: true): SystemSymbol.chevronDown.image
        case .recursiveCall: SystemSymbol.arrowTriangle2Circlepath.image
        case .loading: SystemSymbol.hourglass.image
        case .failure: SystemSymbol.exclamationmarkTriangle.image
        }
        #endif
    }
}

extension ColorDescriptor {
    /// The colour, dynamic where the system's is: it follows the appearance it is drawn in.
    public var color: NSUIColor {
        switch self {
        case .secondaryLabel:
            #if os(macOS)
            NSColor.secondaryLabelColor
            #else
            UIColor.secondaryLabel
            #endif
        case .tertiaryLabel:
            #if os(macOS)
            NSColor.tertiaryLabelColor
            #else
            UIColor.tertiaryLabel
            #endif
        case .imageKind(let kind):
            kind.iconColor
        case .namingWordCategory(let category):
            Self.namingWordCloudPalette[category.paletteIndex]
        case .namingWordCloudCanvas:
            NSUIColor(light: Self.color(hex: 0xFCFCFB), dark: Self.color(hex: 0x1A1A19))
        }
    }

    /// The first three colours of the reference categorical palette, which stay apart from each other
    /// in light and dark, and for colour-blind eyes, on the cloud's canvas.
    private static let namingWordCloudPalette: [NSUIColor] = [
        NSUIColor(light: color(hex: 0x2A78D6), dark: color(hex: 0x3987E5)),
        NSUIColor(light: color(hex: 0xEB6834), dark: color(hex: 0xD95926)),
        NSUIColor(light: color(hex: 0x1BAF7A), dark: color(hex: 0x199E70)),
    ]

    private static func color(hex: UInt32) -> NSUIColor {
        NSUIColor(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

/// The images of the descriptors no other cache keeps — the system symbols and the Find navigator's
/// symbols, which used to be static constants of the code that showed them.
@MainActor
private enum IconDescriptorImageCache {
    private static var imagesByDescriptor: [IconDescriptor: NSUIImage] = [:]

    static func image(for descriptor: IconDescriptor, drawing draw: () -> NSUIImage) -> NSUIImage {
        if let image = imagesByDescriptor[descriptor] {
            return image
        }
        let image = draw()
        imagesByDescriptor[descriptor] = image
        return image
    }
}
