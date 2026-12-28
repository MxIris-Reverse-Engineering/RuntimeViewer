public import Foundation
public import RuntimeViewerCommunication

extension RuntimeEngine {
    /// An engine that reads `file` in this process: the images of a Mach-O
    /// file, a bundle or a dyld shared cache, and of the cache it is paired
    /// with, parsed as files — nothing is loaded or run. What the file
    /// service runs for the one file it was started for; `connect()` without a
    /// credential starts it.
    ///
    /// Throws `RuntimeFileError` when the file or its paired cache
    /// cannot be opened.
    public init(
        reading file: RuntimeFile,
        source: RuntimeSource? = nil,
        engineID: String = UUID().uuidString,
        hostInfo: RuntimeHostInfo = RuntimeHostInfo(
            hostID: RuntimeNetworkBonjour.localInstanceID,
            hostName: RuntimeNetworkBonjour.localHostName,
        )
    ) throws {
        try self.init(
            reading: file,
            source: source,
            engineID: engineID,
            hostInfo: hostInfo,
            exclaveBundleCacheDirectory: nil,
            hostExclaveKitCacheURLProvider: { RuntimeExclaveKit.hostCacheURL() }
        )
    }

    init(
        reading file: RuntimeFile,
        source: RuntimeSource? = nil,
        engineID: String = UUID().uuidString,
        hostInfo: RuntimeHostInfo = RuntimeHostInfo(
            hostID: RuntimeNetworkBonjour.localInstanceID,
            hostName: RuntimeNetworkBonjour.localHostName,
        ),
        exclaveBundleCacheDirectory: URL?,
        hostExclaveKitCacheURLProvider: () -> URL? = { RuntimeExclaveKit.hostCacheURL() }
    ) throws {
        let catalog = try RuntimeFileImageCatalog(
            file: file,
            exclaveBundleCacheDirectory: exclaveBundleCacheDirectory,
            hostExclaveKitCacheURLProvider: hostExclaveKitCacheURLProvider
        )
        guard let placeholderPath = catalog.imagePaths().first,
              let placeholderImage = catalog.machO(forImagePath: placeholderPath)
        else {
            throw RuntimeFileError.unsupportedContent(file.url)
        }
        self.init(
            source: source ?? file.source,
            engineID: engineID,
            hostInfo: hostInfo,
            originChain: [RuntimeNetworkBonjour.localInstanceID],
            pushesRuntimeData: true,
            bookmarkScope: nil,
            imageIndex: RuntimeImageIndex(catalog: catalog, placeholderImage: placeholderImage),
        )
    }
}
