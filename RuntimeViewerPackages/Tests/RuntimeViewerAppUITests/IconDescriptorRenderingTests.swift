import AppKit
import UniformTypeIdentifiers
import Testing
import RuntimeViewerUI
@testable import RuntimeViewerAppCore
@testable import RuntimeViewerAppUI

/// RuntimeViewerAppCore describes the icons and colours it shows as values; RuntimeViewerAppUI draws
/// them (proposal `app-core-without-ui-models`). Every description has to come out as an image, the same
/// image every time — a view that compares the images it was given redraws only when they differ — and a
/// colour.
///
/// On the main actor because the icons are drawn there, as the app draws them.
@Suite("Drawing the icon and colour descriptors")
@MainActor
struct IconDescriptorRenderingTests {
    private static let descriptors: [IconDescriptor] =
        SystemSymbol.allCases.map(IconDescriptor.systemSymbol)
            + RuntimeImageKind.allCases.map(IconDescriptor.imageKind)
            + [
                .runtimeObject(.objc(.type(.class))),
                .glyph(RuntimeObjectIcon.glyph(text: "f", color: .green, size: 14)),
                .findResultSymbol(.match),
                .findResultSymbol(.unresolved),
                .findResultSymbol(.disclosure(isExpanded: false)),
                .findResultSymbol(.disclosure(isExpanded: true)),
                .findResultSymbol(.recursiveCall),
                .findResultSymbol(.loading),
                .findResultSymbol(.failure),
                .runtimeEngine(engineID: "no-such-engine"),
            ]

    @Test("every icon descriptor draws an image", arguments: IconDescriptorRenderingTests.descriptors)
    func everyIconDescriptorDrawsAnImage(descriptor: IconDescriptor) {
        let image = descriptor.image
        #expect(image.size.width > 0 && image.size.height > 0, "\(descriptor) drew an empty image")
    }

    @Test("the same icon descriptor gives back the same image", arguments: IconDescriptorRenderingTests.descriptors)
    func theSameIconDescriptorReturnsTheSameCachedImage(descriptor: IconDescriptor) {
        #expect(descriptor.image === descriptor.image)
    }

    @Test("a glyph is drawn at the size it names")
    func glyphIsDrawnAtItsSize() {
        let image = IconDescriptor.runtimeObject(.swift(.type(.struct)), size: 14).image
        #expect(image.size == NSSize(width: 14, height: 14))
    }

    /// The provider a test gets follows no engine manager, so it finds no engine by its identifier; the
    /// live one finds none once the engine has gone away.
    @Test("an engine the provider cannot find draws the generic executable icon")
    func anUnknownEngineIDDrawsThePlaceholder() {
        let image = IconDescriptor.runtimeEngine(engineID: "no-such-engine").image
        #expect(image.tiffRepresentation == NSWorkspace.shared.icon(for: .unixExecutable).tiffRepresentation)
    }

    /// At the start of an Open Quickly result's path a picture takes Xcode's 12-point square, the
    /// layout size of the path's icon attachment.
    @Test("a picture at the start of a line of text is drawn in the square it is given")
    func pictureInLineIsDrawnInItsSquare() {
        let configuration = NSImage.SymbolConfiguration(pointSize: 15, weight: .bold, scale: .small)

        let engineIcon = IconDescriptor.runtimeEngine(engineID: "no-such-engine").inlineImage(symbolConfiguration: configuration, pictureSide: 12)
        let glyph = IconDescriptor.runtimeObject(.swift(.type(.struct)), size: 24).inlineImage(symbolConfiguration: configuration, pictureSide: 12)

        #expect(engineIcon.size == NSSize(width: 12, height: 12))
        #expect(glyph.size == NSSize(width: 12, height: 12))
    }

    /// A machine's glyph is a wide symbol — a Mac Studio's is 19 × 11 — which a square would shrink to
    /// a sliver beside 15-point text; Xcode puts a symbol in a path at the text's point size instead.
    @Test("a symbol at the start of a line of text keeps its proportions at the configuration's size")
    func symbolInLineKeepsItsProportions() throws {
        let symbol = try #require(NSImage(systemSymbolName: "macstudio", accessibilityDescription: nil))
        let configuration = NSImage.SymbolConfiguration(pointSize: 15, weight: .bold, scale: .small)

        let image = IconDescriptor.inlineImage(for: .symbol(symbol), symbolConfiguration: configuration, pictureSide: 12)
        let expectedImage = try #require(symbol.withSymbolConfiguration(configuration))

        #expect(image.size == expectedImage.size)
        #expect(image.size.width > 12)
    }

    @Test("each colour descriptor resolves to the colour it names", arguments: [
        (ColorDescriptor.secondaryLabel, NSColor.secondaryLabelColor),
        (.tertiaryLabel, .tertiaryLabelColor),
    ] + RuntimeImageKind.allCases.map { (ColorDescriptor.imageKind($0), $0.iconColor) })
    func colorDescriptorResolves(descriptor: ColorDescriptor, expectedColor: NSColor) {
        #expect(descriptor.color == expectedColor)
    }
}
