@_exported import MachOImageTree

/// A node of the tree of images, which MachOImageTree has for this app and Machina.
///
/// It is in the users' bookmarks (`RuntimeImageBookmark`) and is what engines of any version send each other, so
/// what it encodes to never changes: the package's `StoredFormTests` hold it to what 3.1.0 wrote.
public typealias RuntimeImageNode = MachOImageNode
