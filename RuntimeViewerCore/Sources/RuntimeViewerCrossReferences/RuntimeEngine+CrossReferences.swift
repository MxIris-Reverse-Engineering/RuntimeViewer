public import RuntimeViewerCore
import RuntimeViewerCommunication

extension RuntimeEngine {
    /// What `subject` references — its callees — decoding that function only.
    ///
    /// An engine whose process predates this module has no handler for the
    /// command, and the call throws.
    public func callees(
        of subject: RuntimeCrossReferenceSubject,
        options: RuntimeCrossReferenceQueryOptions = RuntimeCrossReferenceQueryOptions()
    ) async throws -> RuntimeCrossReferenceQueryResult {
        try checkCrossReferencesAreServed(.crossReferenceCallees)
        return try await dispatch(RuntimeCrossReferences.CalleesCommand(subject: subject, options: options))
    }

    /// Who references `subject` within `scope` — its callers — among the
    /// images the engine has indexed; an image named that is not indexed is
    /// an error.
    ///
    /// The images that cannot reference the subject are filtered out first —
    /// by the names they import (a C or Objective-C function's, or one
    /// another image re-exports it under), by the images they link (a Swift
    /// function's), or by the selectors they reference — and the rest are
    /// scanned in the engine's process, as many at a time as
    /// ``RuntimeCrossReferenceQueryOptions/maximumConcurrentScans`` allows.
    /// `reportProgress` hears after each image with what it held, so a
    /// caller that gives up early keeps those; cancelling the caller stops the
    /// scan where it runs.
    public func callers(
        of subject: RuntimeCrossReferenceSubject,
        in scope: RuntimeCrossReferenceScope = .indexedImages,
        options: RuntimeCrossReferenceQueryOptions = RuntimeCrossReferenceQueryOptions(),
        reportProgress: (@Sendable (RuntimeCrossReferenceQueryProgress) async -> Void)? = nil
    ) async throws -> RuntimeCrossReferenceQueryResult {
        try checkCrossReferencesAreServed(.crossReferenceCallers)
        return try await dispatch(RuntimeCrossReferences.CallersCommand(subject: subject, scope: scope, options: options), onProgress: reportProgress)
    }

    /// Which functions reference the type `object` within `scope`: an
    /// Objective-C class, or a Swift struct, enum or class.
    ///
    /// A reference is an instruction that takes the class or the type's
    /// metadata — by address, through a GOT slot, by calling its metadata
    /// accessor — or instantiates a mangled name that names the type. Scanned
    /// and reported like ``callers(of:in:options:reportProgress:)``.
    public func typeReferences(
        to object: RuntimeObject,
        in scope: RuntimeCrossReferenceScope = .indexedImages,
        options: RuntimeCrossReferenceQueryOptions = RuntimeCrossReferenceQueryOptions(),
        reportProgress: (@Sendable (RuntimeCrossReferenceQueryProgress) async -> Void)? = nil
    ) async throws -> RuntimeCrossReferenceQueryResult {
        try checkCrossReferencesAreServed(.crossReferenceTypeReferences)
        return try await dispatch(RuntimeCrossReferences.TypeReferencesCommand(object: object, scope: scope, options: options), onProgress: reportProgress)
    }

    /// Prepares the cross references of an image the engine has indexed,
    /// ahead of the queries that will read them: the engine's process scans
    /// the image once and keeps what callers and type queries read, so that
    /// a query naming ``RuntimeCrossReferenceQueryOptions/preparedIndexByteLimit``
    /// answers from it without scanning. An image already prepared, or being
    /// prepared for a query, is not prepared again.
    ///
    /// `reportProgress` hears how many of the image's functions are scanned
    /// as the scan goes. Throws `CancellationError` when cancelled — which
    /// stops the preparation where it runs, unless a query waits for it — and
    /// ``RuntimeCrossReferenceError/imageNotIndexed(path:)`` for an image the
    /// engine has not indexed.
    public func prepareCrossReferences(
        forImageAt imagePath: String,
        options: RuntimeCrossReferencePreparationOptions,
        reportProgress: (@Sendable (RuntimeCrossReferencePreparationProgress) async -> Void)? = nil
    ) async throws -> RuntimeCrossReferencePreparation {
        try checkCrossReferencesAreServed(.crossReferencePrepare)
        switch try await dispatch(RuntimeCrossReferences.PrepareCommand(imagePath: imagePath, options: options), onProgress: reportProgress) {
        case .prepared(let preparation):
            return preparation
        case .cancelled:
            throw CancellationError()
        case .imageNotIndexed:
            throw RuntimeCrossReferenceError.imageNotIndexed(path: imagePath)
        }
    }

    /// Sets the most bytes of prepared cross references the engine's process
    /// keeps, dropping the images queried least recently past it; zero drops
    /// them all.
    public func setPreparedCrossReferenceByteLimit(_ byteLimit: Int) async throws {
        try checkCrossReferencesAreServed(.crossReferenceSetPreparedByteLimit)
        _ = try await dispatch(RuntimeCrossReferences.SetPreparedByteLimitCommand(byteLimit: byteLimit))
    }

    /// What each unslid address is in the engine's process: inside which
    /// function, a stub and where it leads, a pointer slot and what it holds,
    /// a string, the nearest symbol — in the order asked. `imagePath` names
    /// the image whose addresses they are; without it each is read in the
    /// first image that maps it, the shared cache first.
    public func symbolicate(_ addresses: [UInt64], inImageAt imagePath: String? = nil) async throws -> [RuntimeAddressSymbolication] {
        try checkCrossReferencesAreServed(.crossReferenceSymbolicate)
        return try await dispatch(RuntimeCrossReferences.SymbolicateCommand(addresses: addresses, imagePath: imagePath))
    }

    /// Where the images of the engine's process define a symbol named
    /// `name`, with its leading underscore: what their export tries and
    /// symbol tables say. A function's location is what a callers or callees
    /// query takes as ``RuntimeCrossReferenceSubject/function(imagePath:address:)``.
    public func locations(ofSymbolNamed name: String) async throws -> [RuntimeSymbolLocation] {
        try checkCrossReferencesAreServed(.crossReferenceLocateSymbol)
        return try await dispatch(RuntimeCrossReferences.LocateSymbolCommand(name: name))
    }

    /// How many bytes of prepared cross references the engine's process keeps
    /// now — what a zero limit frees — as their preparations estimated them.
    /// Throws for a peer older than the command.
    public func preparedCrossReferenceByteCount() async throws -> Int {
        try checkCrossReferencesAreServed(.crossReferencePreparedByteCount)
        return try await dispatch(RuntimeCrossReferences.PreparedByteCountCommand())
    }

    /// The functions of an image the engine's process maps, in address
    /// order: where each starts, its size, what names it and where the name
    /// came from — and, for a function nothing names, who calls it and where
    /// its address is taken, which takes a scan of the whole image's code.
    /// The image need not be indexed. Throws for a peer older than the
    /// command.
    public func functions(
        inImageAt imagePath: String,
        options: RuntimeFunctionListOptions = RuntimeFunctionListOptions()
    ) async throws -> RuntimeFunctionList {
        try checkCrossReferencesAreServed(.crossReferenceFunctions)
        return try await dispatch(RuntimeCrossReferences.FunctionsCommand(imagePath: imagePath, options: options))
    }

    /// One function of an image the engine's process maps, decoded
    /// instruction by instruction and annotated by swift-disassembler's
    /// annotated disassembly: Capstone's operands, addresses included, and
    /// a comment at the end of each line naming what a call or a branch
    /// reaches and every other address an instruction makes. A function nothing names is headed with who
    /// calls it and where its address is taken, which takes a scan of the
    /// whole image's code. Throws for a peer older than the command.
    ///
    /// `style` picks the annotated disassembly's aligned or compact layout.
    /// A peer that predates the style ignores it and answers with the
    /// aligned text.
    public func disassembly(
        of function: RuntimeFunctionSelector,
        inImageAt imagePath: String,
        style: RuntimeDisassemblyTextStyle = .aligned
    ) async throws -> RuntimeFunctionDisassembly {
        try checkCrossReferencesAreServed(.crossReferenceDisassemble)
        return try await dispatch(RuntimeCrossReferences.DisassembleCommand(function: function, imagePath: imagePath, style: style))
    }
}

extension RuntimeEngine {
    /// Throws before anything is dispatched when no answer can come.
    ///
    /// A build without the analysis asks nothing at all and throws
    /// ``RuntimeCrossReferenceError/unavailableInThisBuild``: its own processes
    /// installed no command, and over XPC a command the serving process has no
    /// handler for is dropped, not answered — the request would wait forever.
    ///
    /// Cross references are read from arm64 code mapped into the process
    /// serving the engine, and a file's images are never mapped into
    /// one. So an engine reading a file — whether its own process reads it or
    /// the file service does, which links this module but is never asked —
    /// answers the way a peer without these commands does, without asking:
    /// every caller already reads that answer as a source that cannot serve
    /// cross references.
    fileprivate func checkCrossReferencesAreServed(_ commandName: RuntimeEngine.CommandName) throws {
        guard RuntimeCrossReferences.isAvailable else {
            throw RuntimeCrossReferenceError.unavailableInThisBuild
        }
        switch source {
        case .file, .driverKitCache, .kernelCache, .exclaveKitCache:
            throw RuntimeNetworkRequestError.unknownCommand(named: commandName.commandName)
        default:
            return
        }
    }
}
