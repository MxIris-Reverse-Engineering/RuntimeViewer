import Foundation
import Testing
import RuntimeViewerCore
@testable import RuntimeViewerAppCore
import RuntimeViewerAppTestingSupport

/// What a row of an empty editor pane's start page shows (proposal `editor-start-page`): the
/// item's name, and under it a path that starts with the engine, as Xcode's initial editor starts a
/// recent file's path with its SDK or project.
@Suite("Start page rows")
struct ContentStartPageItemCellViewModelTests {
    @Test("an object row shows its display name under the engine and its image")
    func objectRowShowsEngineAndImage() {
        let object = Fixtures.runtimeObject(name: "_TtC5Sample4View", displayName: "View", imagePath: "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit")

        let row = ContentStartPageItemCellViewModel(item: .object(object), engineName: "My Mac", engineID: "engine")

        #expect(row.appearance.title == "View")
        #expect(row.appearance.pathComponents == ["My Mac", "AppKit"])
        #expect(row.appearance.pathIcon == .runtimeEngine(engineID: "engine"))
    }

    @Test("an object row's glyph is drawn in its own colours, with no tint")
    func objectRowIconHasNoTint() {
        let object = Fixtures.runtimeObject(name: "_TtC5Sample4View", displayName: "View", imagePath: "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit")

        let row = ContentStartPageItemCellViewModel(item: .object(object), engineName: "My Mac", engineID: "engine")

        #expect(row.appearance.iconColor == nil)
    }

    @Test("an image row tints its kind's symbol in the colour Xcode draws that kind of file in")
    func imageRowIconIsTintedInItsKindsColour() {
        let row = ContentStartPageItemCellViewModel(item: .image(path: "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"), engineName: "My Mac", engineID: "engine")

        #expect(row.appearance.icon == .imageKind(.framework))
        #expect(row.appearance.iconColor == .imageKind(.framework))
    }

    @Test("a recent row's name carries no marks")
    func recentRowTitleCarriesNoMarks() {
        let row = ContentStartPageItemCellViewModel(item: .image(path: "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"), engineName: "My Mac", engineID: "engine")

        #expect(row.appearance.titleText == RowText("AppKit"))
    }

    @Test("a search result marks what the query matched in its name and leaves the rest secondary, as Xcode's Open Quickly does")
    func searchResultTitleMarksTheMatchedCharacters() {
        let row = ContentStartPageItemCellViewModel(
            item: .image(path: "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"),
            engineName: "My Mac",
            engineID: "engine",
            titleMatchedRanges: [NSRange(location: 0, length: 3)]
        )

        #expect(row.appearance.title == "AppKit")
        #expect(row.appearance.titleText.runs == [RowText.Run("App", role: .emphasized), RowText.Run("Kit", role: .secondary)])
    }

    @Test("the same item matched differently is a row with other content, so the list draws it again")
    func differentMatchesAreDifferentContent() {
        let imagePath = "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"
        let matchedByApp = ContentStartPageItemCellViewModel(item: .image(path: imagePath), engineName: "My Mac", engineID: "engine", titleMatchedRanges: [NSRange(location: 0, length: 3)])
        let matchedByKit = ContentStartPageItemCellViewModel(item: .image(path: imagePath), engineName: "My Mac", engineID: "engine", titleMatchedRanges: [NSRange(location: 3, length: 3)])

        #expect(matchedByApp.differenceIdentifier == matchedByKit.differenceIdentifier)
        #expect(!matchedByApp.isContentEqual(to: matchedByKit))
    }

    @Test("an image inside a bundle is shown under the folder holding the bundle")
    func imageInsideBundleIsShownUnderTheBundlesFolder() {
        let row = ContentStartPageItemCellViewModel(item: .image(path: "/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"), engineName: "My Mac", engineID: "engine")

        #expect(row.appearance.title == "AppKit")
        #expect(row.appearance.pathComponents == ["My Mac", "Frameworks"])
    }

    @Test("an image in a bundle inside another bundle is shown under the folder holding the nearer one")
    func imageInNestedBundleIsShownUnderTheNearerBundlesFolder() {
        let imagePath = "/Applications/Xcode.app/Contents/SharedFrameworks/DVTKit.framework/Versions/A/DVTKit"

        #expect(ContentStartPageItemCellViewModel.containingFolderName(ofImageAt: imagePath) == "SharedFrameworks")
    }

    @Test("an image outside any bundle is shown under its own folder")
    func imageOutsideBundlesIsShownUnderItsOwnFolder() {
        #expect(ContentStartPageItemCellViewModel.containingFolderName(ofImageAt: "/usr/lib/libobjc.A.dylib") == "lib")
    }

    @Test("an image at the root has no folder")
    func imageAtTheRootHasNoFolder() {
        let row = ContentStartPageItemCellViewModel(item: .image(path: "/dyld"), engineName: "My Mac", engineID: "engine")

        #expect(row.appearance.pathComponents == ["My Mac"])
    }
}
