import RuntimeViewerCore

// The commands run in the process that serves the engine: the analysis reads
// that process's own images, and the dyld shared cache it maps. A host asking
// a remote engine gets the far process's answer through the connection.
//
// The structs are the requests' wire format, so every build has them; only
// their `perform` needs the analysis, which a build without the
// `SwiftDisassembler` trait lacks (`RuntimeCrossReferences.isAvailable`).
extension RuntimeCrossReferences {
    /// What one function references.
    struct CalleesCommand: RuntimeEngineCommand {
        let subject: RuntimeCrossReferenceSubject
        let options: RuntimeCrossReferenceQueryOptions

        static var commandName: String { RuntimeEngine.CommandName.crossReferenceCallees.commandName }

        /// The image of the function decoded — which is also where its callees'
        /// names are read from.
        var subjectImagePath: String? {
            switch subject {
            case .function(let imagePath, _):
                imagePath
            case .member(let member):
                member.object.imagePath.isEmpty ? nil : member.object.imagePath
            case .selector:
                nil
            }
        }

        func perform(on engine: RuntimeEngine) async throws -> RuntimeCrossReferenceQueryResult {
            #if SwiftDisassembler
            return try await CrossReferenceQuery(engine: engine).callees(of: subject, options: options)
            #else
            // Unreachable: install() registers no command in this build, and
            // the client methods throw before dispatching.
            throw RuntimeCrossReferenceError.unavailableInThisBuild
            #endif
        }
    }

    /// Who references a function, a member or a selector.
    struct CallersCommand: RuntimeEngineProgressCommand {
        typealias Response = RuntimeCrossReferenceQueryResult
        typealias Progress = RuntimeCrossReferenceQueryProgress

        let subject: RuntimeCrossReferenceSubject
        let scope: RuntimeCrossReferenceScope
        let options: RuntimeCrossReferenceQueryOptions

        static var commandName: String { RuntimeEngine.CommandName.crossReferenceCallers.commandName }

        /// New with this module, so every peer that serves it also knows
        /// `cancelRequest`: cancelling a caller stops the scan where it runs.
        static var cancelsAcrossConnections: Bool { true }

        /// The image scanned when the scope names one; a scan of every indexed
        /// image has no single subject.
        var subjectImagePath: String? { scope.scannedImagePath }

        func perform(
            on engine: RuntimeEngine,
            reportProgress: @escaping @Sendable (RuntimeCrossReferenceQueryProgress) async -> Void
        ) async throws -> RuntimeCrossReferenceQueryResult {
            #if SwiftDisassembler
            return try await CrossReferenceQuery(engine: engine).callers(of: subject, in: scope, options: options, reportProgress: reportProgress)
            #else
            // Unreachable: install() registers no command in this build, and
            // the client methods throw before dispatching.
            throw RuntimeCrossReferenceError.unavailableInThisBuild
            #endif
        }
    }

    /// Which functions reference a type.
    struct TypeReferencesCommand: RuntimeEngineProgressCommand {
        typealias Response = RuntimeCrossReferenceQueryResult
        typealias Progress = RuntimeCrossReferenceQueryProgress

        let object: RuntimeObject
        let scope: RuntimeCrossReferenceScope
        let options: RuntimeCrossReferenceQueryOptions

        static var commandName: String { RuntimeEngine.CommandName.crossReferenceTypeReferences.commandName }

        /// New with this module, like the callers: every peer that serves it
        /// also knows `cancelRequest`.
        static var cancelsAcrossConnections: Bool { true }

        /// Like the callers': the image scanned when the scope names one.
        var subjectImagePath: String? { scope.scannedImagePath }

        func perform(
            on engine: RuntimeEngine,
            reportProgress: @escaping @Sendable (RuntimeCrossReferenceQueryProgress) async -> Void
        ) async throws -> RuntimeCrossReferenceQueryResult {
            #if SwiftDisassembler
            return try await CrossReferenceQuery(engine: engine).typeReferences(to: object, in: scope, options: options, reportProgress: reportProgress)
            #else
            // Unreachable: install() registers no command in this build, and
            // the client methods throw before dispatching.
            throw RuntimeCrossReferenceError.unavailableInThisBuild
            #endif
        }
    }

    /// Prepares an image's cross references ahead of the queries.
    struct PrepareCommand: RuntimeEngineProgressCommand {
        typealias Response = RuntimeCrossReferencePreparationOutcome
        typealias Progress = RuntimeCrossReferencePreparationProgress

        let imagePath: String
        let options: RuntimeCrossReferencePreparationOptions

        static var commandName: String { RuntimeEngine.CommandName.crossReferencePrepare.commandName }

        /// New with the preparation, so every peer that serves it also knows
        /// `cancelRequest`: a host that stops waiting stops the preparation
        /// where it runs, unless a query still waits for it.
        static var cancelsAcrossConnections: Bool { true }

        var subjectImagePath: String? { imagePath }

        func perform(
            on engine: RuntimeEngine,
            reportProgress: @escaping @Sendable (RuntimeCrossReferencePreparationProgress) async -> Void
        ) async throws -> RuntimeCrossReferencePreparationOutcome {
            #if SwiftDisassembler
            do {
                return .prepared(try await CrossReferenceQuery(engine: engine).prepare(imageAt: imagePath, options: options, reportProgress: reportProgress))
            } catch is CancellationError {
                return .cancelled
            } catch RuntimeCrossReferenceError.imageNotIndexed {
                return .imageNotIndexed
            }
            #else
            // Unreachable: install() registers no command in this build, and
            // the client methods throw before dispatching.
            throw RuntimeCrossReferenceError.unavailableInThisBuild
            #endif
        }
    }

    /// Sets how many bytes of prepared cross references the serving process keeps; about that process, no image.
    struct SetPreparedByteLimitCommand: RuntimeEngineCommand {
        let byteLimit: Int

        static var commandName: String { RuntimeEngine.CommandName.crossReferenceSetPreparedByteLimit.commandName }

        func perform(on engine: RuntimeEngine) async throws -> RuntimeEngineEmpty {
            #if SwiftDisassembler
            CrossReferenceQuery(engine: engine).setPreparedByteLimit(byteLimit)
            return RuntimeEngineEmpty()
            #else
            // Unreachable: install() registers no command in this build, and
            // the client methods throw before dispatching.
            throw RuntimeCrossReferenceError.unavailableInThisBuild
            #endif
        }
    }

    /// How many bytes of prepared cross references the serving process keeps now; about that process, no image.
    struct PreparedByteCountCommand: RuntimeEngineCommand {
        static var commandName: String { RuntimeEngine.CommandName.crossReferencePreparedByteCount.commandName }

        func perform(on engine: RuntimeEngine) async throws -> Int {
            #if SwiftDisassembler
            return CrossReferenceQuery(engine: engine).preparedByteCount
            #else
            // Unreachable: install() registers no command in this build, and
            // the client methods throw before dispatching.
            throw RuntimeCrossReferenceError.unavailableInThisBuild
            #endif
        }
    }

    /// What each unslid address is.
    struct SymbolicateCommand: RuntimeEngineCommand {
        let addresses: [UInt64]
        /// The image whose addresses these are; `nil` reads each in the first
        /// image that maps it, the shared cache first.
        let imagePath: String?

        static var commandName: String { RuntimeEngine.CommandName.crossReferenceSymbolicate.commandName }

        /// The image named, whose owner answers; without one, the serving
        /// process alone, which maps the whole shared cache.
        var subjectImagePath: String? { imagePath }

        func perform(on engine: RuntimeEngine) async throws -> [RuntimeAddressSymbolication] {
            #if SwiftDisassembler
            return try CrossReferenceQuery(engine: engine).symbolicate(addresses, inImageAt: imagePath)
            #else
            // Unreachable: install() registers no command in this build, and
            // the client methods throw before dispatching.
            throw RuntimeCrossReferenceError.unavailableInThisBuild
            #endif
        }
    }

    /// Where the images of the serving process define a symbol.
    ///
    /// No image of its own: the serving process alone answers, from every
    /// image it maps — the whole shared cache and the images it loaded — the
    /// same images its callers and callees are read from.
    struct LocateSymbolCommand: RuntimeEngineCommand {
        let name: String

        static var commandName: String { RuntimeEngine.CommandName.crossReferenceLocateSymbol.commandName }

        func perform(on engine: RuntimeEngine) async throws -> [RuntimeSymbolLocation] {
            #if SwiftDisassembler
            return try CrossReferenceQuery(engine: engine).locations(ofSymbolNamed: name)
            #else
            // Unreachable: install() registers no command in this build, and
            // the client methods throw before dispatching.
            throw RuntimeCrossReferenceError.unavailableInThisBuild
            #endif
        }
    }
}

extension RuntimeCrossReferences {
    /// An image's functions.
    struct FunctionsCommand: RuntimeEngineCommand {
        let imagePath: String
        let options: RuntimeFunctionListOptions

        static var commandName: String { RuntimeEngine.CommandName.crossReferenceFunctions.commandName }

        /// The image listed, whose owner answers.
        var subjectImagePath: String? { imagePath }

        func perform(on engine: RuntimeEngine) async throws -> RuntimeFunctionList {
            #if SwiftDisassembler
            return try await CrossReferenceQuery(engine: engine).functions(inImageAt: imagePath, options: options)
            #else
            // Unreachable: install() registers no command in this build, and
            // the client methods throw before dispatching.
            throw RuntimeCrossReferenceError.unavailableInThisBuild
            #endif
        }
    }

    /// One function's annotated disassembly.
    struct DisassembleCommand: RuntimeEngineCommand {
        let function: RuntimeFunctionSelector
        let imagePath: String
        /// How the text is laid out. A peer that predates it ignores it and
        /// answers with the aligned text.
        let style: RuntimeDisassemblyTextStyle

        init(function: RuntimeFunctionSelector, imagePath: String, style: RuntimeDisassemblyTextStyle = .aligned) {
            self.function = function
            self.imagePath = imagePath
            self.style = style
        }

        private enum CodingKeys: String, CodingKey {
            case function
            case imagePath
            case style
        }

        /// Written out so that a request from a peer that predates `style`
        /// still decodes, as the aligned text it asked for: the synthesized
        /// decoder throws `keyNotFound` for it.
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            function = try container.decode(RuntimeFunctionSelector.self, forKey: .function)
            imagePath = try container.decode(String.self, forKey: .imagePath)
            style = try container.decodeIfPresent(RuntimeDisassemblyTextStyle.self, forKey: .style) ?? .aligned
        }

        static var commandName: String { RuntimeEngine.CommandName.crossReferenceDisassemble.commandName }

        /// The image the function is in, whose owner decodes it.
        var subjectImagePath: String? { imagePath }

        func perform(on engine: RuntimeEngine) async throws -> RuntimeFunctionDisassembly {
            #if SwiftDisassembler
            return try await CrossReferenceQuery(engine: engine).disassembly(of: function, inImageAt: imagePath, style: style)
            #else
            // Unreachable: install() registers no command in this build, and
            // the client methods throw before dispatching.
            throw RuntimeCrossReferenceError.unavailableInThisBuild
            #endif
        }
    }
}

private extension RuntimeCrossReferenceScope {
    /// The one image a query in this scope scans, if it scans one.
    var scannedImagePath: String? {
        switch self {
        case .image(let path):
            path
        case .indexedImages:
            nil
        }
    }
}
