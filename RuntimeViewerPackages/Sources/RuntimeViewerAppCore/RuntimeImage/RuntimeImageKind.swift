import MachOImageTree

/// What a node of the image tree, or the image at a path, is. A view model names its icon and colour as
/// `IconDescriptor.imageKind(_:)` and `ColorDescriptor.imageKind(_:)`; MachOImageTreeUI, which
/// RuntimeViewerAppUI re-exports, has the symbol and the colour (`icon`, `iconColor`, `coloredIcon`).
public typealias RuntimeImageKind = MachOImageKind
