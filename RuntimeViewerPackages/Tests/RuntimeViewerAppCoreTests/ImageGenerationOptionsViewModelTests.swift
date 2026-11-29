#if os(macOS)

import Foundation
import RuntimeViewerArchitectures
import RuntimeViewerCore
import RuntimeViewerSettings
import Testing
import Dependencies
@testable import RuntimeViewerEngineManagement
@testable import RuntimeViewerAppCore
import RuntimeViewerAppTestingSupport

/// One image's Generation Options in the popover the toolbar's Generation Options button opens, and
/// which image that button acts on (proposals `generation-options-image-overrides` and
/// `generation-options-toolbar-popover`).
@Suite("Image Generation Options")
@MainActor
struct ImageGenerationOptionsViewModelTests {
    private let environment = ViewModelTestEnvironment()

    private let otherImagePath = "/usr/lib/libOther.dylib"

    private var engine: RuntimeEngine { environment.documentState.runtimeEngine }

    private struct Harness {
        let viewModel: ImageGenerationOptionsViewModel
        let router: MockRouter<MainRoute>
        let appRouter: MockRouter<AppRoute>
        let updates: PublishRelay<GenerationOptionsMutation>
        let reverts: PublishRelay<Settings.GenerationOption>
        let revertAll: PublishRelay<Void>
        let showGlobalOptions: PublishRelay<Void>
        let output: ImageGenerationOptionsViewModel.Output

        /// The overridden options once they satisfy `predicate`: the popover hears the settings one
        /// main-queue turn after they change.
        func overriddenOptions(where predicate: @escaping (Set<Settings.GenerationOption>) -> Bool) async throws -> Set<Settings.GenerationOption> {
            try await nextValue(from: output.overriddenOptions, where: predicate)
        }
    }

    private func makeHarness(imagePath: String = Fixtures.sampleImagePath) -> Harness {
        let router = MockRouter<MainRoute>()
        let appRouter = MockRouter<AppRoute>()
        let viewModel = withDependencies {
            $0.appRouter = appRouter
        } operation: {
            environment.make { ImageGenerationOptionsViewModel(imagePath: imagePath, documentState: environment.documentState, router: router) }
        }
        let updates = PublishRelay<GenerationOptionsMutation>()
        let reverts = PublishRelay<Settings.GenerationOption>()
        let revertAll = PublishRelay<Void>()
        let showGlobalOptions = PublishRelay<Void>()
        let output = viewModel.transform(ImageGenerationOptionsViewModel.Input(
            updateOption: updates.asSignal(),
            revertOption: reverts.asSignal(),
            revertAll: revertAll.asSignal(),
            showGlobalOptions: showGlobalOptions.asSignal()
        ))
        return Harness(viewModel: viewModel, router: router, appRouter: appRouter, updates: updates, reverts: reverts, revertAll: revertAll, showGlobalOptions: showGlobalOptions, output: output)
    }

    /// The document window's view model, whose toolbar button opens the popover.
    private func makeMainViewModel(router: MockRouter<MainRoute>) -> (viewModel: MainViewModel, manager: RuntimeEngineManager) {
        let manager = RuntimeEngineManager(configuration: .application, startupHandler: { _ in })
        let viewModel = withDependencies {
            $0.runtimeEngineManager = manager
        } operation: {
            environment.make { MainViewModel(documentState: environment.documentState, router: router) }
        }
        return (viewModel, manager)
    }

    // MARK: - Which image the toolbar button acts on

    @Test("the toolbar button acts on the image of the object the focused pane shows")
    func toolbarButtonTargetsTheFocusedPanesImage() throws {
        let imageTree = Fixtures.imageTree(rootName: "Others", imagePaths: [Fixtures.sampleImagePath, otherImagePath])
        environment.documentState.selectionRouter.trigger(.switchImage(try #require(imageTree.leaf(forImagePath: otherImagePath))))
        environment.documentState.selectionRouter.trigger(.open(Fixtures.runtimeObject(imagePath: Fixtures.sampleImagePath), in: .focusedTab))

        #expect(environment.documentState.imagePathForGenerationOptions == Fixtures.sampleImagePath)

        environment.documentState.selectionRouter.trigger(.openImage(otherImagePath, in: .focusedTab))
        #expect(environment.documentState.imagePathForGenerationOptions == otherImagePath, "an image page acts on its image")
    }

    @Test("on an empty tab the toolbar button acts on the image the sidebar has open")
    func toolbarButtonFallsBackToTheSidebarsImageOnAnEmptyTab() throws {
        let imageTree = Fixtures.imageTree(rootName: "Others", imagePaths: [Fixtures.sampleImagePath, otherImagePath])
        environment.documentState.selectionRouter.trigger(.switchImage(try #require(imageTree.leaf(forImagePath: otherImagePath))))

        #expect(environment.documentState.imagePathForGenerationOptions == otherImagePath)
    }

    @Test("without an image on screen or in the sidebar the toolbar button has nothing to act on")
    func toolbarButtonHasNothingToActOnWithoutAnImage() {
        #expect(environment.documentState.imagePathForGenerationOptions == nil)
    }

    @Test("clicking the toolbar button opens the Generation Options of the image the focused pane shows")
    func generationOptionsButtonOpensTheFocusedPanesImage() {
        let router = MockRouter<MainRoute>()
        let (viewModel, manager) = makeMainViewModel(router: router)
        defer { withExtendedLifetime((viewModel, router, manager)) {} }
        let generationOptionsClick = PublishRelay<Void>()
        _ = viewModel.transform(MainViewModelTests.input(generationOptionsClick: generationOptionsClick.asSignal()))

        generationOptionsClick.accept(())
        #expect(router.triggeredRoutes.isEmpty, "with no image there is nothing to open")

        environment.documentState.selectionRouter.trigger(.open(Fixtures.runtimeObject(imagePath: Fixtures.sampleImagePath), in: .focusedTab))
        generationOptionsClick.accept(())

        #expect(router.triggeredRoutes.count == 1)
        if case .imageGenerationOptions(let imagePath)? = router.triggeredRoutes.first {
            #expect(imagePath == Fixtures.sampleImagePath)
        } else {
            Issue.record("expected the image's Generation Options, got \(router.triggeredRoutes)")
        }
    }

    @Test("the toolbar button is disabled until the window has an image to act on")
    func generationOptionsButtonIsDisabledWithoutAnImage() async throws {
        let router = MockRouter<MainRoute>()
        let (viewModel, manager) = makeMainViewModel(router: router)
        defer { withExtendedLifetime((viewModel, router, manager)) {} }
        let output = viewModel.transform(MainViewModelTests.emptyInput)

        let isEnabledWithoutImage = try await nextValue(from: output.isGenerationOptionsEnabled)
        #expect(isEnabledWithoutImage == false)

        let imageTree = Fixtures.imageTree(rootName: "Others", imagePaths: [otherImagePath])
        environment.documentState.selectionRouter.trigger(.switchImage(try #require(imageTree.leaf(forImagePath: otherImagePath))))

        let isEnabledWithImage = try await nextValue(from: output.isGenerationOptionsEnabled) { $0 }
        #expect(isEnabledWithImage)
    }

    // MARK: - The popover

    @Test("the popover shows the image's effective options and marks the overridden ones")
    func popoverShowsEffectiveValuesAndMarksOverriddenOptions() throws {
        environment.settings.generationOptions.global.objcHeaderOptions.stripOverrides = true
        environment.settings.generationOptions.updateOverride(forImageAt: Fixtures.sampleImagePath, in: engine) {
            $0.swiftInterfaceOptions.printFieldOffset = true
        }
        let harness = makeHarness()

        #expect(harness.viewModel.effectiveOptions.swiftInterfaceOptions.printFieldOffset)
        #expect(harness.viewModel.effectiveOptions.objcHeaderOptions.stripOverrides, "the options it does not override follow the global ones")
        #expect(harness.viewModel.overriddenOptions == [.swiftPrintFieldOffset])
    }

    @Test("changing an option in the popover records it as the image's override, not a global change")
    func changingAnOptionInThePopoverRecordsAnOverride() async throws {
        let harness = makeHarness()

        harness.updates.accept { $0.swiftInterfaceOptions.memberSortOrder = .byOffset }

        #expect(environment.settings.generationOptions.effectiveOptions(forImageAt: Fixtures.sampleImagePath, in: engine).swiftInterfaceOptions.memberSortOrder == .byOffset)
        #expect(environment.settings.generationOptions.global.swiftInterfaceOptions.memberSortOrder == .byCategory)
        #expect(try await harness.overriddenOptions { !$0.isEmpty } == [.swiftMemberSortOrder])
        #expect(environment.settings.generationOptions.effectiveOptions(forImageAt: otherImagePath, in: engine).swiftInterfaceOptions.memberSortOrder == .byCategory)
    }

    @Test("reverting an option puts it back on the global value, and the others stay")
    func revertingAnOptionReturnsItToTheGlobalValue() async throws {
        let harness = makeHarness()
        harness.updates.accept {
            $0.swiftInterfaceOptions.printFieldOffset = true
            $0.swiftInterfaceOptions.expandsMacros = true
        }
        _ = try await harness.overriddenOptions { $0.count == 2 }

        harness.reverts.accept(.swiftPrintFieldOffset)

        #expect(try await harness.overriddenOptions { $0.count == 1 } == [.swiftExpandsMacros])
        #expect(!harness.viewModel.effectiveOptions.swiftInterfaceOptions.printFieldOffset)
        #expect(harness.viewModel.effectiveOptions.swiftInterfaceOptions.expandsMacros)
    }

    @Test("Revert All puts every option of the image back on the global ones")
    func revertAllRemovesTheImagesOverride() async throws {
        let harness = makeHarness()
        harness.updates.accept {
            $0.swiftInterfaceOptions.printFieldOffset = true
            $0.objcHeaderOptions.addIvarOffsetComments = true
        }
        #expect(try await nextValue(from: harness.output.canRevertAll) { $0 })

        harness.revertAll.accept(())

        #expect(environment.settings.generationOptions.imageOverrides.isEmpty)
        #expect(try await harness.overriddenOptions { $0.isEmpty }.isEmpty)
        #expect(try await nextValue(from: harness.output.canRevertAll) { !$0 } == false)
        #expect(harness.viewModel.effectiveOptions == environment.settings.generationOptions.global)
    }

    @Test("the popover follows a change of the global options made in Settings while it is open")
    func popoverFollowsGlobalChangesMadeInSettings() async throws {
        let harness = makeHarness()

        environment.settings.generationOptions.global.objcHeaderOptions.addMethodIMPAddressComments = true

        let options = try await nextValue(from: harness.output.options) { $0.objcHeaderOptions.addMethodIMPAddressComments }
        #expect(options.objcHeaderOptions.addMethodIMPAddressComments)
        #expect(harness.viewModel.overriddenOptions.isEmpty, "a global change is no override")
    }

    @Test("Global Options… closes the popover and opens Settings › Generation Options")
    func globalOptionsClosesThePopoverAndOpensTheSettingsPage() {
        let harness = makeHarness()

        harness.showGlobalOptions.accept(())

        #expect(harness.appRouter.triggeredRoutes.count == 1)
        if case .settingsPage(let page)? = harness.appRouter.triggeredRoutes.first {
            #expect(page == .generationOptions)
        } else {
            Issue.record("expected the Generation Options page, got \(harness.appRouter.triggeredRoutes)")
        }
        #expect(harness.router.triggeredRoutes.count == 1)
        if case .closePopover? = harness.router.triggeredRoutes.first {} else {
            Issue.record("expected the popover to be closed, got \(harness.router.triggeredRoutes)")
        }
    }
}

#endif
