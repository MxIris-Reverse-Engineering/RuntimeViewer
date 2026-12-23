import Foundation
import IDEKitCore

/// One run of a kind of background work and how it ended, what the toolbar's activity display shows.
public typealias RuntimeActivityReport = ActivityReport<ReportCategory>

/// An engine's reports at one moment: the runs under way and the last one that ended.
public typealias RuntimeActivityReportsSnapshot = ActivityReportsSnapshot<ReportCategory>

/// Follows one kind of background work from its first item to its last.
package typealias RuntimeActivityRunTracker = ActivityRunTracker<ReportCategory>

/// Picks the report a window shows, and says when to look again, as Xcode's activity view does.
package typealias RuntimeActivityReportSelector = ActivityReportSelector<ReportCategory>

extension ReportCategory: ActivityCategoryDescribing {
    /// What the display calls the work while it runs.
    public var runningTitle: String {
        switch self {
        case .backgroundIndexing:
            "Indexing"
        case .searchableInterfaces:
            "Building Searchable Interfaces"
        case .crossReferences:
            "Preparing Cross References"
        case .importedTypeNames:
            "Indexing Imported Type Names"
        // The reporter tracks no manual loads; the words are there for when it does.
        case .manualLoading:
            "Loading"
        }
    }

    /// What the display calls the work once it has ended, ahead of the outcome.
    public var subject: String {
        switch self {
        case .backgroundIndexing:
            "Indexing"
        case .searchableInterfaces:
            "Searchable Interfaces"
        case .crossReferences:
            "Cross References"
        case .importedTypeNames:
            "Imported Type Names"
        case .manualLoading:
            "Manual Loading"
        }
    }

    public func itemNoun(forCount count: Int) -> String {
        switch self {
        case .importedTypeNames:
            count == 1 ? "batch" : "batches"
        case .backgroundIndexing, .searchableInterfaces, .crossReferences, .manualLoading:
            count == 1 ? "image" : "images"
        }
    }

    public func outcomeText(for outcome: ActivityOutcome) -> String {
        switch (outcome, self) {
        case (.succeeded, .backgroundIndexing):
            "Succeeded"
        case (.succeeded, .searchableInterfaces):
            "Built"
        case (.succeeded, .crossReferences):
            "Prepared"
        case (.succeeded, .importedTypeNames):
            "Indexed"
        case (.succeeded, .manualLoading):
            "Loaded"
        case (.failed, _):
            "Failed"
        case (.cancelled, _):
            "Cancelled"
        }
    }
}
