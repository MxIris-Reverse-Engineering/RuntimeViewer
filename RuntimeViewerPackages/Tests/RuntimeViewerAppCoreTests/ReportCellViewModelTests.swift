import Foundation
import RuntimeViewerArchitectures
import Testing
@testable import RuntimeViewerAppCore

/// A Report navigator row publishes what it shows as one appearance: an update that changes
/// several parts of the row is one event, and an update that changes nothing is none. The cell
/// redraws on every event, and a running row is updated many times a second.
@Suite("ReportCellViewModel")
@MainActor
struct ReportCellViewModelTests {
    private static let foundationPath = "/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation"

    @Test("an update that changes several parts of a row publishes them in one event")
    func updatePublishesOneEvent() {
        let cellViewModel = ReportCellViewModel(identifier: .corpusBuild(imagePath: Self.foundationPath))
        cellViewModel.update(icon: ReportOutline.corpusIcon, title: "Foundation", detail: "Waiting", toolTip: Self.foundationPath)
        let recorder = AppearanceRecorder(observing: cellViewModel)

        cellViewModel.update(icon: ReportOutline.corpusIcon, title: "Foundation", detail: "37% · 950 of 2559", status: .running, toolTip: Self.foundationPath)

        #expect(recorder.publishedAppearances == [
            ReportCellViewModel.Appearance(icon: ReportOutline.corpusIcon, title: "Foundation", detail: "37% · 950 of 2559", status: .running, toolTip: Self.foundationPath),
        ])
    }

    @Test("an update that repeats what a row already shows publishes nothing")
    func repeatedUpdatePublishesNothing() {
        let cellViewModel = ReportCellViewModel(identifier: .corpusBuild(imagePath: Self.foundationPath))
        cellViewModel.update(icon: ReportOutline.corpusIcon, title: "Foundation", detail: "Waiting", toolTip: Self.foundationPath)
        let recorder = AppearanceRecorder(observing: cellViewModel)

        cellViewModel.update(icon: ReportOutline.corpusIcon, title: "Foundation", detail: "Waiting", toolTip: Self.foundationPath)

        #expect(recorder.publishedAppearances.isEmpty)
    }

    /// The iOS family's row draws Cancel as the appearance arrives, reading `isCancellable` then: a
    /// batch that ended kept its Cancel button while the flag was set after the appearance.
    @Test("a row whose work ends reads as no longer cancellable when its appearance arrives")
    func cancellabilityIsCurrentWhenTheAppearanceArrives() {
        let cellViewModel = ReportCellViewModel(identifier: .corpusBuild(imagePath: Self.foundationPath))
        cellViewModel.update(icon: ReportOutline.corpusIcon, title: "Foundation", detail: "37%", status: .running, isCancellable: true)
        var cancellabilityOnArrival: [Bool] = []
        let subscription = cellViewModel.$appearance.skip(1).subscribeOnNext { _ in
            cancellabilityOnArrival.append(cellViewModel.isCancellable)
        }
        defer { subscription.dispose() }

        cellViewModel.update(icon: ReportOutline.corpusIcon, title: "Foundation", detail: "Done", status: .none, isCancellable: false)

        #expect(cancellabilityOnArrival == [false])
    }

    @Test("an update that only changes whether the work can be cancelled publishes the row once")
    func cancellabilityAlonePublishes() {
        let cellViewModel = ReportCellViewModel(identifier: .corpusBuild(imagePath: Self.foundationPath))
        cellViewModel.update(icon: ReportOutline.corpusIcon, title: "Foundation", detail: "Waiting", isCancellable: false)
        let recorder = AppearanceRecorder(observing: cellViewModel)

        cellViewModel.update(icon: ReportOutline.corpusIcon, title: "Foundation", detail: "Waiting", isCancellable: true)

        #expect(recorder.publishedAppearances.count == 1)
        #expect(cellViewModel.isCancellable)
    }
}

/// Records what `$appearance` publishes after the recorder subscribes. The relay emits
/// synchronously, so the record is complete as soon as `update` returns.
@MainActor
private final class AppearanceRecorder {
    private(set) var publishedAppearances: [ReportCellViewModel.Appearance] = []

    private let disposeBag = DisposeBag()

    init(observing cellViewModel: ReportCellViewModel) {
        cellViewModel.$appearance
            .skip(1) // the relay replays the current appearance on subscribe
            .subscribeOnNext { [weak self] appearance in
                guard let self else { return }
                publishedAppearances.append(appearance)
            }
            .disposed(by: disposeBag)
    }
}
