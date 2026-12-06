import RuntimeViewerCore

/// The cross-reference commands' wire names.
///
/// They keep Core's namespace prefix, as the injection commands do: the
/// assembled string is the wire contract, and every command of every module
/// shares one prefix so that moving a declaration between modules changes no
/// byte that crosses a process boundary.
///
/// Internal, like Core's own: a command name is not API.
extension RuntimeEngine.CommandName {
    /// What one function references: decodes that function only.
    static let crossReferenceCallees = Self("crossReferenceCallees")

    /// Who references a function, a member or a selector, across the images
    /// of a scope. Reports progress, with each image's findings, and is
    /// withdrawn from the serving process when its caller is cancelled.
    static let crossReferenceCallers = Self("crossReferenceCallers")

    /// Which functions reference a type, across the images of a scope.
    /// Reports progress like the callers, and is withdrawn the same way.
    static let crossReferenceTypeReferences = Self("crossReferenceTypeReferences")

    /// Prepares an indexed image's cross references ahead of the queries
    /// that will read them. Reports the functions scanned, and is withdrawn
    /// like the callers.
    static let crossReferencePrepare = Self("crossReferencePrepare")

    /// Sets the most bytes of prepared cross references the serving process
    /// keeps; zero drops them all.
    static let crossReferenceSetPreparedByteLimit = Self("crossReferenceSetPreparedByteLimit")

    /// How many bytes of prepared cross references the serving process keeps
    /// now: what a zero limit frees. A peer older than it has no handler, and
    /// the app then shows no size.
    static let crossReferencePreparedByteCount = Self("crossReferencePreparedByteCount")

    /// What each of a list of unslid addresses is: a function and the offset
    /// into it, a stub, a pointer slot, a string, a symbol.
    static let crossReferenceSymbolicate = Self("crossReferenceSymbolicate")

    /// Where the serving process's images define a symbol, by its name.
    static let crossReferenceLocateSymbol = Self("crossReferenceLocateSymbol")

    /// An image's functions: where each starts, its size, what names it,
    /// and for one nothing names, who calls it and where its address is
    /// taken.
    static let crossReferenceFunctions = Self("crossReferenceFunctions")

    /// One function's annotated disassembly, picked by an address in it or
    /// by its name.
    static let crossReferenceDisassemble = Self("crossReferenceDisassemble")
}
