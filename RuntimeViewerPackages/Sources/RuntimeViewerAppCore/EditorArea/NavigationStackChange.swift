import Foundation

/// How a navigation stack showing `currentSteps` becomes one showing `desiredSteps`, keeping the
/// pages the two have in common from the bottom up — what the iOS family's content column does to
/// its stack after every route, so that the stack shows the active tab's history a page per step.
public enum NavigationStackChange: Hashable, Sendable {
    /// The stack shows the desired steps already.
    case none

    /// One page more on top of the current ones.
    case push(NavigationStackStep)

    /// The first `keepingCount` pages, fewer than there are and at least one, are all that stay.
    case pop(keepingCount: Int)

    /// The first `keepingCount` pages stay and `appending` goes on top of them; animated while the
    /// stack stays on the same tab and goes to another step, not when only the top page is built
    /// again.
    case replace(keepingCount: Int, appending: [NavigationStackStep], isAnimated: Bool)

    /// - Parameter rebuildingTopPage: the top page is built again even when it shows the desired
    ///   step already — an explicit opening of the object on screen (`SelectionRoute.rebuildsTopPage`),
    ///   which retries its interface or reveals a Find hit in it. The new page takes the old one's
    ///   place without animation: the stack goes nowhere.
    public init(from currentSteps: [NavigationStackStep], to desiredSteps: [NavigationStackStep], rebuildingTopPage: Bool = false) {
        let keepingCount = zip(currentSteps, desiredSteps).prefix { currentStep, desiredStep in currentStep == desiredStep }.count
        if rebuildingTopPage, keepingCount > 0, keepingCount == currentSteps.count, keepingCount == desiredSteps.count {
            self = .replace(keepingCount: keepingCount - 1, appending: [desiredSteps[keepingCount - 1]], isAnimated: false)
            return
        }

        if keepingCount == currentSteps.count, keepingCount == desiredSteps.count {
            self = .none
        } else if keepingCount == currentSteps.count, desiredSteps.count == keepingCount + 1 {
            self = .push(desiredSteps[keepingCount])
        } else if keepingCount == desiredSteps.count, keepingCount < currentSteps.count, keepingCount >= 1 {
            self = .pop(keepingCount: keepingCount)
        } else {
            let staysOnTheSameTab = currentSteps.first?.tabID == desiredSteps.first?.tabID
            self = .replace(keepingCount: keepingCount, appending: Array(desiredSteps[keepingCount...]), isAnimated: staysOnTheSameTab)
        }
    }
}
