import Foundation
import RuntimeViewerCrossReferences
import RuntimeViewerArchitectures
import RuntimeViewerCore
import Testing
@testable import RuntimeViewerAppCore
import RuntimeViewerAppTestingSupport

/// The commands every context menu offers on a runtime object, and what each
/// does (proposal `context-menus`).
@Suite("RuntimeObjectAction")
@MainActor
struct RuntimeObjectActionTests {
    private let router = MockRouter<InspectorRoute>()

    /// Find Type References, which a build without cross references never offers
    /// (`CrossReferenceAvailabilityTests`).
    private static let findTypeReferences: [RuntimeObjectAction] = RuntimeCrossReferences.isAvailable ? [.findTypeReferences] : []

    @Test("an Objective-C class offers every command, in menu order")
    func objectiveCClassOffersEveryCommand() {
        let nsObject = Fixtures.runtimeObject(name: "NSObject", kind: .objc(.type(.class)), imagePath: TestImages.libobjc)

        let expectedActions: [RuntimeObjectAction] = [.openInNewTab, .openInNextEditorPane, .openGeneratedInterface] + Self.findTypeReferences + [.copyName]
        #expect(RuntimeObjectAction.actions(for: nsObject) == expectedActions)
    }

    @Test("an Objective-C protocol has a Generated Interface but no type references")
    func objectiveCProtocolHasNoTypeReferences() {
        let nsCopying = Fixtures.runtimeObject(name: "NSCopying", kind: .objc(.type(.protocol)), imagePath: TestImages.libobjc)

        #expect(RuntimeObjectAction.actions(for: nsCopying) == [.openInNewTab, .openInNextEditorPane, .openGeneratedInterface, .copyName])
    }

    @Test("a Swift struct has type references but no Generated Interface")
    func swiftStructHasNoGeneratedInterface() {
        let url = Fixtures.runtimeObject(name: "10Foundation3URLV", kind: .swift(.type(.struct)), imagePath: TestImages.foundation)

        let expectedActions: [RuntimeObjectAction] = [.openInNewTab, .openInNextEditorPane] + Self.findTypeReferences + [.copyName]
        #expect(RuntimeObjectAction.actions(for: url) == expectedActions)
    }

    // MARK: - A window with one editor pane

    @Test("a window with one pane drops Open in Next Editor Pane and keeps Find Type References where the build has it")
    func singlePaneWindowOmitsNextPane() {
        let url = Fixtures.runtimeObject(name: "10Foundation3URLV", kind: .swift(.type(.struct)), imagePath: TestImages.foundation)

        // Open in Next Editor Pane is in the full list, so leaving it out is the window's doing; the
        // iOS family has the Find navigator, so Find Type References stays (proposal `ios-sidebar-navigators`).
        #expect(RuntimeObjectAction.actions(for: url).contains(.openInNextEditorPane))
        let expectedActions: [RuntimeObjectAction] = [.openInNewTab] + Self.findTypeReferences + [.copyName]
        #expect(RuntimeObjectAction.actionsInSinglePaneWindow(for: url) == expectedActions)
    }

    @Test("a window with one pane keeps the Generated Interface of an object that has one, in menu order")
    func singlePaneWindowKeepsGeneratedInterfaceWhenOffered() {
        let nsObject = Fixtures.runtimeObject(name: "NSObject", kind: .objc(.type(.class)), imagePath: TestImages.libobjc)

        let expectedActions: [RuntimeObjectAction] = [.openInNewTab, .openGeneratedInterface] + Self.findTypeReferences + [.copyName]
        #expect(RuntimeObjectAction.actionsInSinglePaneWindow(for: nsObject) == expectedActions)
    }

    @Test("a link in a window with one pane leaves out Open Generated Interface, which would skip resolving the link's target")
    func linkInSinglePaneWindowOmitsGeneratedInterface() {
        let nsObject = Fixtures.runtimeObject(name: "NSObject", kind: .objc(.type(.class)), imagePath: TestImages.libobjc)

        // The object offers it, so leaving it out is the link's doing.
        #expect(RuntimeObjectAction.actionsInSinglePaneWindow(for: nsObject).contains(.openGeneratedInterface))
        let expectedActions: [RuntimeObjectAction] = [.openInNewTab] + Self.findTypeReferences + [.copyName]
        #expect(RuntimeObjectAction.actionsInSinglePaneWindow(forLinkTo: nsObject) == expectedActions)
    }

    @Test("Open in New Tab opens the object in a new tab of the focused pane")
    func openInNewTabOpensANewTab() async throws {
        let harness = try await Harness.make(router: router)
        defer { withExtendedLifetime(harness.viewModel) {} }
        let nsObject = try await harness.nsObject()
        // Show another object on screen, so the object is not open already and does get a tab of its own (an open one is brought forward instead).
        harness.environment.documentState.selectionRouter.trigger(.open(Fixtures.runtimeObject(name: "Elsewhere", kind: .objc(.type(.class))), in: .focusedTab))
        _ = try await nextValue(from: harness.environment.documentState.$editorArea) { $0.focusedPane.tabs.count == 1 }

        harness.viewModel.perform(.openInNewTab, on: nsObject)

        let editorArea = try await nextValue(from: harness.environment.documentState.$editorArea) { $0.focusedPane.tabs.count == 2 }
        #expect(editorArea.focusedPane.tabs[1].object == nsObject)
    }

    @Test("Find Type References runs the command in the Find session", .enabled(if: RuntimeCrossReferences.isAvailable))
    func findTypeReferencesRunsTheCommand() async throws {
        let harness = try await Harness.make(router: router)
        defer { withExtendedLifetime(harness.viewModel) {} }
        let nsObject = try await harness.nsObject()
        // Made inside the environment, so it records into the environment's defaults.
        let session = harness.environment.make { harness.environment.documentState.findSession }

        harness.viewModel.perform(.findTypeReferences, on: nsObject)

        #expect(session.query.mode == .typeReferences)
        #expect(session.query.crossReferenceRoot == .type(nsObject))
    }

    @Test("Copy Name puts the listed name on the pasteboard")
    func copyNameCopiesTheListedName() async throws {
        let harness = try await Harness.make(router: router)
        defer { withExtendedLifetime(harness.viewModel) {} }
        let nsObject = try await harness.nsObject()

        harness.viewModel.perform(.copyName, on: nsObject)

        #expect(harness.environment.pasteboard.copiedStrings == [nsObject.displayName])
    }

    // MARK: - Helpers

    /// A view model to carry the commands out on: any will do, as they all
    /// inherit `perform(_:on:)`.
    @MainActor
    private struct Harness {
        let environment: ViewModelTestEnvironment
        let viewModel: InspectorPlaceholderViewModel

        static func make(router: MockRouter<InspectorRoute>) async throws -> Harness {
            let engine = try await TestRuntimeEngine.shared()
            let environment = ViewModelTestEnvironment(runtimeEngine: engine)
            let viewModel = environment.make {
                InspectorPlaceholderViewModel(documentState: environment.documentState, router: router)
            }
            return Harness(environment: environment, viewModel: viewModel)
        }

        func nsObject() async throws -> RuntimeObject {
            let objects = try await environment.documentState.runtimeEngine.objects(in: TestImages.libobjc)
            return try #require(objects.first { $0.name == "NSObject" && $0.kind == .objc(.type(.class)) })
        }
    }
}
