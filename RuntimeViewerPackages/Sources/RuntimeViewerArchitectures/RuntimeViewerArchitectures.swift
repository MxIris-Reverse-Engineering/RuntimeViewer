@_exported import RxSwift
@_exported import RxCocoa

// @_exported import RxSwiftExt
@_exported import RxSwiftPlus
@_exported import RxSwiftPlusMacro
@_exported import RxCombine
@_exported import RxDefaultsPlus
@_exported import RxEnumKit
@_exported import EnumKit
@_exported import RxConcurrency
// `Differentiable` on every platform: RxAppKit re-exports it too, RxUIKit does not.
@_exported import DifferenceKit

@_exported import SwiftCoordinator
@_exported import RxCoordinator

@_exported import SwiftNavigation

#if canImport(AppKit) && !targetEnvironment(macCatalyst)
@_exported import RxAppKit
@_exported import AppKitCoordinator
#endif

#if canImport(UIKit) && !os(macOS)
@_exported import RxUIKit
@_exported import UIKitCoordinator
#endif

@_exported import Dependencies

public extension ObservableType {
    func observeOnMainScheduler() -> Observable<Element> {
        observe(on: MainScheduler.instance)
    }
}
