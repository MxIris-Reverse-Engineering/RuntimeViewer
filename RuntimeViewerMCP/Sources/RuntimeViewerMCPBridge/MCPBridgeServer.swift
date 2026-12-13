import Foundation
import FoundationToolbox
import RuntimeViewerCore
import RuntimeViewerCrossReferences
import RuntimeViewerAppCore
import RuntimeViewerSettings
import Dependencies
import SwiftMCP

// MARK: - Error

enum MCPBridgeError: LocalizedError {
    case noTypeSelected
    case typeNotFound(name: String, scope: String)
    case imageNotLoaded(path: String)
    case imageNotFound(name: String)
    case imageLoadFailed(path: String, reason: String)
    case noImagesLoaded
    case noMatchingImages(query: String)
    case noTypesFound(scope: String)
    case interfaceGenerationFailed(typeName: String, reason: String)
    case operationFailed(String)

    var errorDescription: String? {
        switch self {
        case .noTypeSelected:
            return "No type is currently selected in the specified window."
        case .typeNotFound(let name, let scope):
            return "Type '\(name)' not found in \(scope). Please verify the type name is correct, or use searchTypes to find available types."
        case .imageNotLoaded(let path):
            return "Image '\(path)' is not loaded. Please call loadImage with this imagePath first."
        case .imageNotFound(let name):
            return "No loaded image matches '\(name)'. Please call searchImages to find the correct image path, then call loadImage to load it."
        case .imageLoadFailed(let path, let reason):
            return "Failed to load image '\(path)': \(reason). The file may not exist or may not be a valid Mach-O binary."
        case .noImagesLoaded:
            return "No images are currently loaded. Please call loadImage to load an image first, or open a document in RuntimeViewer."
        case .noMatchingImages(let query):
            return "No images match '\(query)'. Please call listImages to see all available image paths, or verify the query string."
        case .noTypesFound(let scope):
            return "No types found in \(scope). The image may not contain any Objective-C or Swift types, or objects may not have been loaded yet — try calling loadObjects first."
        case .interfaceGenerationFailed(let typeName, let reason):
            return "Failed to generate interface for type '\(typeName)': \(reason)"
        case .operationFailed(let message):
            return message
        }
    }
}

// MARK: - Object Load Result

private enum ObjectLoadResult<T> {
    case success([T])
    case failure(path: String, error: String)
}

// MARK: - MCP Bridge Server

@Loggable
@MCPServer(name: "RuntimeViewer", toolNaming: .pascalCase)
public actor MCPBridgeServer {
    private let documentProvider: MCPBridgeDocumentProvider
    /// How long a cross-reference tool waits for its query before answering
    /// with what it has.
    private let crossReferenceTimeLimit: Duration

    /// What a cross-reference tool waits for: a client times a call out, and
    /// a scan of every indexed image can take longer.
    static let defaultCrossReferenceTimeLimit: Duration = .seconds(30)

    /// How many functions the Functions tool lists when not given a limit:
    /// a framework has tens of thousands, and each one is a row of JSON in
    /// the model's context. Only the tool has it; the command line and
    /// `swift-section` list them all.
    static let defaultFunctionListLimit = 200

    public init(documentProvider: MCPBridgeDocumentProvider) {
        self.init(documentProvider: documentProvider, crossReferenceTimeLimit: Self.defaultCrossReferenceTimeLimit)
    }

    init(documentProvider: MCPBridgeDocumentProvider, crossReferenceTimeLimit: Duration) {
        self.documentProvider = documentProvider
        self.crossReferenceTimeLimit = crossReferenceTimeLimit
    }

    // MARK: - Prompts

    /// Inspect a runtime type's full interface declaration.
    /// Guides you through finding and displaying the generated header for a specific type.
    /// - Parameter typeName: The name of the type to inspect (e.g. 'NSView', 'UIViewController')
    /// - Parameter imageName: Optional framework or image name to narrow the search (e.g. 'AppKit', 'UIKit')
    @MCPPrompt
    func inspectType(typeName: String, imageName: String? = nil) -> [PromptMessage] {
        var text = """
        Please inspect the runtime type "\(typeName)" using RuntimeViewer.

        Steps:
        1. Call listWindows to get a windowIdentifier.
        2. Call searchTypes with query: "\(typeName)"\(imageName.map { ", imageName: \"\($0)\"" } ?? "") to find the exact type.
        3. Call getTypeInterface with the exact typeName\(imageName.map { " and imageName: \"\($0)\"" } ?? "") to retrieve the full interface.
        4. Present the interface text and summarize key properties, methods, and protocols.
        """
        if imageName == nil {
            text += "\n\nIf the type is not found, try calling searchImages first to locate the correct framework."
        }
        return [PromptMessage(role: .user, content: .init(text: text))]
    }

    /// Explore all types in a framework or dynamic library.
    /// Guides you through loading and browsing the contents of an image.
    /// - Parameter frameworkName: The name of the framework to explore (e.g. 'AppKit', 'Foundation', 'SwiftUI')
    @MCPPrompt
    func exploreFramework(frameworkName: String) -> [PromptMessage] {
        let text = """
        Please explore the "\(frameworkName)" framework using RuntimeViewer.

        Steps:
        1. Call listWindows to get a windowIdentifier.
        2. Call searchImages with query: "\(frameworkName)" to find the full image path.
        3. Call loadImage with the imagePath and loadObjects: true.
        4. Call listTypes with the imageName: "\(frameworkName)" to see all types.
        5. Summarize the types by category (classes, protocols, structs, enums) and highlight the most important ones.
        """
        return [PromptMessage(role: .user, content: .init(text: text))]
    }

    /// Compare two runtime types side by side.
    /// Guides you through retrieving and comparing the interfaces of two types.
    /// - Parameter firstType: The first type name to compare
    /// - Parameter secondType: The second type name to compare
    @MCPPrompt
    func compareTypes(firstType: String, secondType: String) -> [PromptMessage] {
        let text = """
        Please compare the runtime types "\(firstType)" and "\(secondType)" using RuntimeViewer.

        Steps:
        1. Call listWindows to get a windowIdentifier.
        2. Call searchTypes for each type to find their exact names and images.
        3. Call getTypeInterface for both types.
        4. Compare their interfaces: common protocols, similar methods, property differences, and inheritance hierarchies.
        """
        return [PromptMessage(role: .user, content: .init(text: text))]
    }

    // MARK: - Window Tools

    /// Lists all open RuntimeViewer document windows. Call this first — every other tool requires a windowIdentifier returned here.
    /// Each entry contains: identifier (stable per window session), display title, key-window flag,
    /// and the currently selected type's name, image path, and image name (if any).
    /// Returns an empty list when no documents are open; in that case, ask the user to launch RuntimeViewer and open a document.
    @MCPTool(hints: [.readOnly])
    func listWindows() async -> MCPListWindowsResponse {
        let windows = await documentProvider.allDocumentContexts().map { context in
            MCPWindowInfo(
                identifier: context.identifier,
                displayName: context.displayName,
                isKeyWindow: context.isKeyWindow,
                selectedTypeName: context.selectedRuntimeObject?.displayName,
                selectedTypeImagePath: context.selectedRuntimeObject?.imagePath,
                selectedTypeImageName: context.selectedRuntimeObject?.imageName
            )
        }
        return MCPListWindowsResponse(windows: windows)
    }

    // MARK: - Type Inspection Tools

    /// Returns the type currently selected in the sidebar of a RuntimeViewer window.
    /// Response includes: name, display name, kind, image path, and the full generated interface text.
    /// Throws an error if no type is selected.
    /// - Parameter windowIdentifier: The window identifier obtained from listWindows
    @MCPTool(hints: [.readOnly])
    func selectedType(windowIdentifier: String) async throws -> MCPSelectedTypeResponse {
        let context = try await documentProvider.documentContext(forIdentifier: windowIdentifier)
        guard let runtimeObject = context.selectedRuntimeObject else {
            throw MCPBridgeError.noTypeSelected
        }

        let engine = context.runtimeEngine
        let options = await generationOptions()

        let interface: RuntimeObjectInterface?
        do {
            interface = try await engine.interface(for: runtimeObject, options: options)
        } catch {
            #log(.error,"Failed to generate interface for selected type '\(runtimeObject.displayName)': \(error)")
            throw MCPBridgeError.interfaceGenerationFailed(typeName: runtimeObject.displayName, reason: error.localizedDescription)
        }

        return MCPSelectedTypeResponse(
            imagePath: runtimeObject.imagePath,
            imageName: runtimeObject.imageName,
            typeName: runtimeObject.name,
            displayName: runtimeObject.displayName,
            typeKind: runtimeObject.kind.description,
            interfaceText: interface?.interfaceString.string
        )
    }

    /// Retrieves the full generated interface declaration for a type by exact name match.
    /// When the image lists the name more than once — a type imported from C and the image's own
    /// extensions and conformances of it, or the extension and the conformances it gives a type of
    /// another module — the interface of each Swift extension and conformance entry of that name
    /// follows the first entry's.
    /// Providing imagePath or imageName restricts the search and is significantly faster;
    /// omitting both searches all previously loaded images.
    /// Use searchTypes first if you are unsure of the exact type name or image.
    /// - Parameter windowIdentifier: The window identifier obtained from listWindows
    /// - Parameter typeName: Exact type name — matches against both internal name and display name
    /// - Parameter imagePath: Full path of the image (framework/dylib) containing the type. Mutually exclusive with imageName.
    /// - Parameter imageName: Short name of the image without path or extension (e.g. 'AppKit'). Case-insensitive. Mutually exclusive with imagePath.
    @MCPTool(hints: [.readOnly])
    func typeInterface(windowIdentifier: String, typeName: String, imagePath: String? = nil, imageName: String? = nil) async throws -> MCPTypeInterfaceResponse {
        let context = try await documentProvider.documentContext(forIdentifier: windowIdentifier)
        let engine = context.runtimeEngine
        let options = await generationOptions()
        let resolvedPaths = try await resolveImagePaths(requestImagePath: imagePath, requestImageName: imageName, selectedImagePath: context.selectedImageNode?.path, engine: engine)

        var objectLoadErrors: [(path: String, error: String)] = []

        for path in resolvedPaths {
            do {
                let objects = try await engine.objects(in: path)
                let entries = objectEntries(named: typeName, in: objects)
                if let runtimeObject = entries.first {
                    var interfaceTexts: [String] = []
                    for entry in entries {
                        do {
                            if let interfaceText = try await engine.interface(for: entry, options: options)?.interfaceString.string {
                                interfaceTexts.append(interfaceText)
                            }
                        } catch {
                            throw MCPBridgeError.interfaceGenerationFailed(typeName: entry.displayName, reason: error.localizedDescription)
                        }
                    }
                    return MCPTypeInterfaceResponse(
                        imagePath: runtimeObject.imagePath,
                        imageName: runtimeObject.imageName,
                        typeName: runtimeObject.name,
                        displayName: runtimeObject.displayName,
                        typeKind: runtimeObject.kind.description,
                        interfaceText: Self.joinedInterfaceText(interfaceTexts),
                        error: nil
                    )
                }
            } catch let error as MCPBridgeError {
                throw error
            } catch {
                #log(.default,"Failed to load objects from image \(path): \(error)")
                objectLoadErrors.append((path: path, error: error.localizedDescription))
                continue
            }
        }

        // If all paths failed to load objects, report that instead of "type not found"
        if !objectLoadErrors.isEmpty && objectLoadErrors.count == resolvedPaths.count {
            let details = objectLoadErrors.map { "'\($0.path)': \($0.error)" }.joined(separator: "; ")
            throw MCPBridgeError.operationFailed("Failed to load objects from all resolved images. Details: \(details). Try calling loadObjects for the target image first.")
        }

        throw MCPBridgeError.typeNotFound(name: typeName, scope: imagePath ?? imageName ?? "all loaded images")
    }

    /// Lists all runtime types in an image.
    /// WARNING: omitting both imagePath and imageName enumerates every type across all loaded images —
    /// this can produce an extremely large response. Always provide imagePath or imageName when possible.
    /// - Parameter windowIdentifier: The window identifier obtained from listWindows
    /// - Parameter imagePath: Full path of the image to list types from. Mutually exclusive with imageName.
    /// - Parameter imageName: Short name of the image without path or extension. Case-insensitive. Mutually exclusive with imagePath.
    @MCPTool(hints: [.idempotent])
    func listTypes(windowIdentifier: String, imagePath: String? = nil, imageName: String? = nil) async throws -> MCPListTypesResponse {
        let context = try await documentProvider.documentContext(forIdentifier: windowIdentifier)
        let engine = context.runtimeEngine
        let resolvedPaths = try await resolveImagePaths(requestImagePath: imagePath, requestImageName: imageName, selectedImagePath: context.selectedImageNode?.path, engine: engine)

        var objectLoadErrors: [(path: String, error: String)] = []

        let allTypes = await withTaskGroup(of: ObjectLoadResult<MCPRuntimeTypeInfo>.self) { group in
            for path in resolvedPaths {
                group.addTask {
                    do {
                        let objects = try await engine.objects(in: path)
                        return .success(self.flattenObjects(objects).map { MCPRuntimeTypeInfo(from: $0) })
                    } catch {
                        #log(.default,"Failed to load objects from image \(path): \(error)")
                        return .failure(path: path, error: error.localizedDescription)
                    }
                }
            }
            var result: [MCPRuntimeTypeInfo] = []
            for await taskResult in group {
                switch taskResult {
                case .success(let types):
                    result.append(contentsOf: types)
                case .failure(let path, let error):
                    objectLoadErrors.append((path: path, error: error))
                }
            }
            return result
        }

        // If all paths failed to load objects, report the errors
        if allTypes.isEmpty && !objectLoadErrors.isEmpty {
            let details = objectLoadErrors.map { "'\($0.path)': \($0.error)" }.joined(separator: "; ")
            throw MCPBridgeError.operationFailed("Failed to load objects from all resolved images. Details: \(details). Try calling loadObjects for the target image first.")
        }

        if allTypes.isEmpty {
            let scope = imagePath ?? imageName ?? "all loaded images"
            throw MCPBridgeError.noTypesFound(scope: scope)
        }

        return MCPListTypesResponse(types: allTypes, error: nil)
    }

    /// Searches for runtime types by name using case-insensitive substring matching.
    /// Returns each match with its display name, kind, full image path, and image name.
    /// This is the preferred way to locate a type when you do not know its exact name or image.
    /// Throws an error if the specified image is not loaded or if no types match the query.
    /// - Parameter windowIdentifier: The window identifier obtained from listWindows
    /// - Parameter query: Case-insensitive substring to match against type names
    /// - Parameter imagePath: Restrict search to a specific image path. Mutually exclusive with imageName.
    /// - Parameter imageName: Restrict search to images matching this short name. Case-insensitive. Mutually exclusive with imagePath.
    @MCPTool(hints: [.idempotent])
    func searchTypes(windowIdentifier: String, query: String, imagePath: String? = nil, imageName: String? = nil) async throws -> MCPSearchTypesResponse {
        let context = try await documentProvider.documentContext(forIdentifier: windowIdentifier)
        let engine = context.runtimeEngine
        let resolvedPaths = try await resolveImagePaths(requestImagePath: imagePath, requestImageName: imageName, selectedImagePath: context.selectedImageNode?.path, engine: engine)

        let queryLowercased = query.lowercased()
        var objectLoadErrors: [(path: String, error: String)] = []

        let results = await withTaskGroup(of: ObjectLoadResult<MCPRuntimeTypeInfo>.self) { group in
            for path in resolvedPaths {
                group.addTask {
                    do {
                        let objects = try await engine.objects(in: path)
                        return .success(self.flattenObjects(objects).compactMap { obj -> MCPRuntimeTypeInfo? in
                            guard obj.name.lowercased().contains(queryLowercased) || obj.displayName.lowercased().contains(queryLowercased) else { return nil }
                            return MCPRuntimeTypeInfo(from: obj)
                        })
                    } catch {
                        #log(.default,"Failed to load objects from image \(path): \(error)")
                        return .failure(path: path, error: error.localizedDescription)
                    }
                }
            }
            var result: [MCPRuntimeTypeInfo] = []
            for await taskResult in group {
                switch taskResult {
                case .success(let types):
                    result.append(contentsOf: types)
                case .failure(let path, let error):
                    objectLoadErrors.append((path: path, error: error))
                }
            }
            return result
        }

        // If all paths failed to load objects, report the errors
        if results.isEmpty && !objectLoadErrors.isEmpty {
            let details = objectLoadErrors.map { "'\($0.path)': \($0.error)" }.joined(separator: "; ")
            throw MCPBridgeError.operationFailed("Failed to load objects from all resolved images. Details: \(details). Try calling loadObjects for the target image first.")
        }

        if results.isEmpty {
            let scope = imagePath ?? imageName ?? "all loaded images"
            throw MCPBridgeError.typeNotFound(name: query, scope: scope)
        }

        return MCPSearchTypesResponse(types: results, error: nil)
    }

    // MARK: - Image Tools

    /// Lists all image paths (frameworks, dylibs, executables) visible to the runtime.
    /// Returns the full file system path of every image registered in dyld.
    /// Use this to discover available images before querying types.
    /// - Parameter windowIdentifier: The window identifier obtained from listWindows
    @MCPTool(hints: [.readOnly])
    func listImages(windowIdentifier: String) async throws -> MCPListImagesResponse {
        let context = try await documentProvider.documentContext(forIdentifier: windowIdentifier)
        let engine = context.runtimeEngine
        let imagePaths = await engine.imageList
        return MCPListImagesResponse(imagePaths: imagePaths.sorted())
    }

    /// Searches all image paths by case-insensitive substring matching.
    /// Use this to find the correct imagePath before calling other tools.
    /// - Parameter windowIdentifier: The window identifier obtained from listWindows
    /// - Parameter query: Case-insensitive substring to match against image paths
    @MCPTool(hints: [.readOnly])
    func searchImages(windowIdentifier: String, query: String) async throws -> MCPSearchImagesResponse {
        let context = try await documentProvider.documentContext(forIdentifier: windowIdentifier)
        let engine = context.runtimeEngine
        let imagePaths = await engine.imageList
        let queryLowercased = query.lowercased()
        let matched = imagePaths.filter { $0.lowercased().contains(queryLowercased) }.sorted()

        if matched.isEmpty {
            throw MCPBridgeError.noMatchingImages(query: query)
        }

        return MCPSearchImagesResponse(imagePaths: matched)
    }

    // MARK: - Member Address Tools

    /// Returns runtime memory addresses of a type's members. Supports both Swift and Objective-C types.
    /// When the image lists the name more than once (see typeInterface), the members of every Swift
    /// extension and conformance entry of that name are included.
    /// Each entry includes: kind, demangled name, symbol name, and hex address.
    /// Useful for setting breakpoints, hooking functions, or correlating disassembly with source symbols.
    /// - Parameter windowIdentifier: The window identifier obtained from listWindows
    /// - Parameter typeName: The name of the type to inspect
    /// - Parameter imagePath: Full path of the image containing the type. Mutually exclusive with imageName.
    /// - Parameter imageName: Short name of the image. Case-insensitive. Mutually exclusive with imagePath.
    /// - Parameter memberName: Filter to members whose name contains this string (case-insensitive).
    @MCPTool(hints: [.readOnly])
    func memberAddresses(windowIdentifier: String, typeName: String, imagePath: String? = nil, imageName: String? = nil, memberName: String? = nil) async throws -> MCPMemberAddressesResponse {
        let context = try await documentProvider.documentContext(forIdentifier: windowIdentifier)
        let engine = context.runtimeEngine
        let resolvedPaths = try await resolveImagePaths(requestImagePath: imagePath, requestImageName: imageName, selectedImagePath: context.selectedImageNode?.path, engine: engine)

        var objectLoadErrors: [(path: String, error: String)] = []

        for path in resolvedPaths {
            do {
                let objects = try await engine.objects(in: path)
                let entries = objectEntries(named: typeName, in: objects)
                if let runtimeObject = entries.first {
                    var members: [RuntimeMemberAddress] = []
                    for entry in entries {
                        members += try await engine.memberAddresses(for: entry, memberName: memberName)
                    }
                    return MCPMemberAddressesResponse(typeName: runtimeObject.displayName, members: members.map { MCPMemberAddressInfo(from: $0) }, error: nil)
                }
            } catch {
                #log(.default,"Failed to load objects from image \(path): \(error)")
                objectLoadErrors.append((path: path, error: error.localizedDescription))
                continue
            }
        }

        // If all paths failed to load objects, report that instead of "type not found"
        if !objectLoadErrors.isEmpty && objectLoadErrors.count == resolvedPaths.count {
            let details = objectLoadErrors.map { "'\($0.path)': \($0.error)" }.joined(separator: "; ")
            throw MCPBridgeError.operationFailed("Failed to load objects from all resolved images. Details: \(details). Try calling loadObjects for the target image first.")
        }

        throw MCPBridgeError.typeNotFound(name: typeName, scope: imagePath ?? imageName ?? "all loaded images")
    }

    // MARK: - Image Loading Tools

    /// Loads and parses an image (framework, dylib, executable) into RuntimeViewer.
    /// Set loadObjects to true to also enumerate runtime objects in a single call.
    /// Returns immediately if the image is already loaded.
    /// - Parameter windowIdentifier: The window identifier obtained from listWindows
    /// - Parameter imagePath: Full file system path of the image to load
    /// - Parameter loadObjects: If true, also enumerate and cache runtime objects. Defaults to false.
    @MCPTool(hints: [.idempotent])
    func loadImage(windowIdentifier: String, imagePath: String, loadObjects: Bool = false) async throws -> MCPLoadImageResponse {
        let context = try await documentProvider.documentContext(forIdentifier: windowIdentifier)
        let engine = context.runtimeEngine
        let loadedPaths = await engine.loadedImagePaths
        let imageAlreadyLoaded = loadedPaths.contains(imagePath)
        if !imageAlreadyLoaded {
            do {
                try await engine.loadImage(at: imagePath)
            } catch {
                #log(.error,"Failed to load image at \(imagePath): \(error)")
                throw MCPBridgeError.operationFailed("Failed to load image: \(error.localizedDescription)")
            }
        }
        var objectsLoaded = await Self.areObjectsLoaded(in: imagePath, on: engine)
        if loadObjects && !objectsLoaded {
            do {
                _ = try await engine.objects(in: imagePath)
                objectsLoaded = true
            } catch {
                #log(.error,"Failed to load objects from \(imagePath): \(error)")
                throw MCPBridgeError.operationFailed("Image loaded but failed to load objects: \(error.localizedDescription)")
            }
        }
        return MCPLoadImageResponse(imagePath: imagePath, alreadyLoaded: imageAlreadyLoaded, objectsLoaded: objectsLoaded, error: nil)
    }

    /// Checks whether an image has been loaded and parsed by RuntimeViewer.
    /// Use this to check before deciding whether to call loadImage.
    /// - Parameter windowIdentifier: The window identifier obtained from listWindows
    /// - Parameter imagePath: Full file system path of the image to check
    @MCPTool(hints: [.readOnly])
    func isImageLoaded(windowIdentifier: String, imagePath: String) async throws -> MCPIsImageLoadedResponse {
        let context = try await documentProvider.documentContext(forIdentifier: windowIdentifier)
        let engine = context.runtimeEngine
        let isLoaded = try await engine.isImageLoaded(path: imagePath)
        return MCPIsImageLoadedResponse(imagePath: imagePath, isLoaded: isLoaded)
    }

    /// Enumerates and caches all runtime objects (types) from a loaded image.
    /// If the image is not yet loaded, it will be loaded automatically.
    /// Once loaded, objects are available for listTypes, searchTypes, getTypeInterface, etc.
    /// - Parameter windowIdentifier: The window identifier obtained from listWindows
    /// - Parameter imagePath: Full file system path of the image to load objects from
    @MCPTool(hints: [.idempotent])
    func loadObjects(windowIdentifier: String, imagePath: String) async throws -> MCPLoadObjectsResponse {
        let context = try await documentProvider.documentContext(forIdentifier: windowIdentifier)
        let engine = context.runtimeEngine
        let alreadyLoaded = await Self.areObjectsLoaded(in: imagePath, on: engine)
        do {
            let objects = try await engine.objects(in: imagePath)
            return MCPLoadObjectsResponse(imagePath: imagePath, alreadyLoaded: alreadyLoaded, objectCount: objects.count, error: nil)
        } catch {
            #log(.error,"Failed to load objects from \(imagePath): \(error)")
            throw MCPBridgeError.operationFailed("Failed to load objects: \(error.localizedDescription)")
        }
    }

    /// Checks whether runtime objects have been enumerated for a given image.
    /// Use this to decide whether to call loadObjects before querying types.
    /// - Parameter windowIdentifier: The window identifier obtained from listWindows
    /// - Parameter imagePath: Full file system path of the image to check
    @MCPTool(hints: [.readOnly])
    func isObjectsLoaded(windowIdentifier: String, imagePath: String) async throws -> MCPIsObjectsLoadedResponse {
        let context = try await documentProvider.documentContext(forIdentifier: windowIdentifier)
        return MCPIsObjectsLoadedResponse(imagePath: imagePath, isLoaded: await Self.areObjectsLoaded(in: imagePath, on: context.runtimeEngine))
    }

    /// Whether `engine` has the image's objects already — loaded through this
    /// bridge, the app's sidebar or background indexing alike.
    ///
    /// The engine is asked, never a record kept here: windows can be on
    /// different engines, and one remembered list of paths made every window
    /// report an image loaded once any had loaded it (CA.14 of the
    /// 2026-11-16 codebase audit). An engine that cannot answer counts as not
    /// loaded, which only costs a load that was not needed.
    private static func areObjectsLoaded(in imagePath: String, on engine: RuntimeEngine) async -> Bool {
        (try? await engine.isImageIndexed(path: imagePath)) ?? false
    }

    // MARK: - Cross Reference Tools

    /// Lists the code that calls a function or method, or sends a selector, across the images the window's engine has indexed — read from their arm64 machine code. Only indexed images are scanned: call loadImage first for the others.
    /// Answers within 30 seconds: a longer scan returns what it found with isComplete false, and calling again continues with the images not yet scanned.
    /// - Parameter windowIdentifier: The window identifier obtained from listWindows
    /// - Parameter target: -[Class selector] or +[Class selector]; a Swift member as memberAddresses names it (SwiftUI.ViewGraph.updateOutputs(at:)); a symbol (_objc_msgSend, CFRelease, a mangled Swift name); an unslid address 0x… together with imagePath or imageName; or, with isSelector, a selector
    /// - Parameter isSelector: Treat target as a selector and list every send of it
    /// - Parameter imagePath: Full path of the image the target is in. An address needs it; it picks one of several definitions of a symbol; with scope "image", it is the image scanned. Mutually exclusive with imageName.
    /// - Parameter imageName: Short name of that image. Mutually exclusive with imagePath.
    /// - Parameter scope: "indexed" (default) scans every indexed image; "image" scans the image named
    /// - Parameter receiverClassName: Keep only sends whose receiver is this class or is unknown
    /// - Parameter limit: Report at most this many references
    @MCPTool(hints: [.readOnly])
    func callers(windowIdentifier: String, target: String, isSelector: Bool = false, imagePath: String? = nil, imageName: String? = nil, scope: String? = nil, receiverClassName: String? = nil, limit: Int? = nil) async throws -> MCPCrossReferencesResponse {
        let context = try await documentProvider.documentContext(forIdentifier: windowIdentifier)
        let engine = context.runtimeEngine
        let targetImagePath = try await crossReferenceImagePath(imagePath: imagePath, imageName: imageName, engine: engine)
        let subject = try await crossReferenceSubject(target, isSelector: isSelector, imagePath: targetImagePath, selectedImagePath: context.selectedImageNode?.path, engine: engine)
        let resolvedScope = try crossReferenceScope(scope, imagePath: targetImagePath)
        let options = RuntimeCrossReferenceQueryOptions(receiverClassName: receiverClassName, resultLimit: limit)
        let outcome = try await Self.references(within: crossReferenceTimeLimit) { reportProgress in
            try await engine.callers(of: subject, in: resolvedScope, options: options, reportProgress: reportProgress)
        }
        return Self.response(subject: Self.description(of: subject), outcome: outcome, timeLimit: crossReferenceTimeLimit)
    }

    /// Lists what a function or method references — calls, sends, types — in instruction order, read from its arm64 machine code.
    /// - Parameter windowIdentifier: The window identifier obtained from listWindows
    /// - Parameter target: Spelled as for callers; a selector has no callees
    /// - Parameter imagePath: Full path of the image the target is in. Mutually exclusive with imageName.
    /// - Parameter imageName: Short name of that image. Mutually exclusive with imagePath.
    /// - Parameter includeRuntimeHelperCalls: Keep retains, releases and other runtime helper calls
    /// - Parameter limit: Report at most this many references
    @MCPTool(hints: [.readOnly])
    func callees(windowIdentifier: String, target: String, imagePath: String? = nil, imageName: String? = nil, includeRuntimeHelperCalls: Bool = false, limit: Int? = nil) async throws -> MCPCrossReferencesResponse {
        let context = try await documentProvider.documentContext(forIdentifier: windowIdentifier)
        let engine = context.runtimeEngine
        let targetImagePath = try await crossReferenceImagePath(imagePath: imagePath, imageName: imageName, engine: engine)
        let subject = try await crossReferenceSubject(target, isSelector: false, imagePath: targetImagePath, selectedImagePath: context.selectedImageNode?.path, engine: engine)
        let options = RuntimeCrossReferenceQueryOptions(includesRuntimeHelperCalls: includeRuntimeHelperCalls, resultLimit: limit)
        let outcome = try await Self.references(within: crossReferenceTimeLimit) { _ in
            try await engine.callees(of: subject, options: options)
        }
        return Self.response(subject: Self.description(of: subject), outcome: outcome, timeLimit: crossReferenceTimeLimit)
    }

    /// Lists the code that references a type — an Objective-C class, or a Swift struct, enum or class — across the indexed images: an instruction that takes the class or the type's metadata, or instantiates a mangled name that names it.
    /// Answers within 30 seconds, like callers.
    /// - Parameter windowIdentifier: The window identifier obtained from listWindows
    /// - Parameter typeName: The name of the type
    /// - Parameter imagePath: Full path of the image that defines the type. Mutually exclusive with imageName.
    /// - Parameter imageName: Short name of that image. Mutually exclusive with imagePath.
    /// - Parameter scope: "indexed" (default) scans every indexed image; "image" scans the image named
    /// - Parameter limit: Report at most this many references
    @MCPTool(hints: [.readOnly])
    func typeReferences(windowIdentifier: String, typeName: String, imagePath: String? = nil, imageName: String? = nil, scope: String? = nil, limit: Int? = nil) async throws -> MCPCrossReferencesResponse {
        let context = try await documentProvider.documentContext(forIdentifier: windowIdentifier)
        let engine = context.runtimeEngine
        let targetImagePath = try await crossReferenceImagePath(imagePath: imagePath, imageName: imageName, engine: engine)
        guard let object = try await crossReferenceType(named: typeName, imagePath: targetImagePath, selectedImagePath: context.selectedImageNode?.path, engine: engine) else {
            throw MCPBridgeError.typeNotFound(name: typeName, scope: imagePath ?? imageName ?? "all loaded images")
        }
        let resolvedScope = try crossReferenceScope(scope, imagePath: targetImagePath)
        let options = RuntimeCrossReferenceQueryOptions(resultLimit: limit)
        let outcome = try await Self.references(within: crossReferenceTimeLimit) { reportProgress in
            try await engine.typeReferences(to: object, in: resolvedScope, options: options, reportProgress: reportProgress)
        }
        return Self.response(subject: object.displayName, outcome: outcome, timeLimit: crossReferenceTimeLimit)
    }

    /// Says what each unslid address is in the window's engine: inside which function and how far into it, a stub and where it leads, a pointer slot and what it holds, a string, or the nearest symbol.
    /// - Parameter windowIdentifier: The window identifier obtained from listWindows
    /// - Parameter addresses: Unslid addresses as hexadecimal strings (0x…)
    /// - Parameter imagePath: Full path of the image the addresses are in; without it each is read in the first image that maps it. Mutually exclusive with imageName.
    /// - Parameter imageName: Short name of that image. Mutually exclusive with imagePath.
    @MCPTool(hints: [.readOnly])
    func symbolicate(windowIdentifier: String, addresses: [String], imagePath: String? = nil, imageName: String? = nil) async throws -> MCPSymbolicateResponse {
        let context = try await documentProvider.documentContext(forIdentifier: windowIdentifier)
        let engine = context.runtimeEngine
        let parsedAddresses = try addresses.map(Self.parseAddress)
        let targetImagePath = try await crossReferenceImagePath(imagePath: imagePath, imageName: imageName, engine: engine)
        let symbolications = try await engine.symbolicate(parsedAddresses, inImageAt: targetImagePath)
        return MCPSymbolicateResponse(symbolications: symbolications.map { MCPAddressSymbolicationInfo(RuntimeAddressSymbolicationRow($0)) })
    }

    // MARK: - Function Tools

    /// Lists an image's functions in address order, read from its arm64 machine code: where each starts, its size, what names it and where the name came from — symbol (the symbol table or the export trie), objc (an Objective-C method list) or swift (Swift metadata). A function nothing names has a context instead of a name: the functions that call it and the functions that take its address, found in its own image, which takes a scan of the whole image's code.
    /// Names are spelled as swift-section prints them: a Swift name demangled with its module, a C symbol with its leading underscore. A framework has tens of thousands of functions: without limit the first 200 are listed, with isComplete false and a note giving how many matched when there are more — narrow the list with nameContains or unnamedOnly, or raise limit. Pass an address or a displayName to disassemble.
    /// - Parameter windowIdentifier: The window identifier obtained from listWindows
    /// - Parameter imagePath: Full path of the image to list. Give it or imageName.
    /// - Parameter imageName: Short name of that image (Foundation, libobjc.A). Give it or imagePath.
    /// - Parameter unnamedOnly: List only the functions nothing names, each with who calls it and where its address is taken
    /// - Parameter nameContains: Keep only the named functions whose displayName contains this text, case-sensitively; a function nothing names never matches
    /// - Parameter limit: List at most this many, the first in address order; a positive number, 200 when not given
    @MCPTool(hints: [.readOnly])
    func functions(windowIdentifier: String, imagePath: String? = nil, imageName: String? = nil, unnamedOnly: Bool = false, nameContains: String? = nil, limit: Int? = nil) async throws -> MCPFunctionsResponse {
        let engine = try await documentProvider.documentContext(forIdentifier: windowIdentifier).runtimeEngine
        if let limit, limit < 1 {
            throw MCPBridgeError.operationFailed("limit takes a positive number, not \(limit).")
        }
        let functionImagePath = try await functionImagePath(imagePath: imagePath, imageName: imageName, engine: engine)
        let options = RuntimeFunctionListOptions(listsOnlyUnnamedFunctions: unnamedOnly, displayNameSubstring: nameContains, resultLimit: limit ?? Self.defaultFunctionListLimit)
        let list = try await engine.functions(inImageAt: functionImagePath, options: options)
        let note: String? = list.isComplete ? nil : "Listed the first \(list.functions.count) of \(list.matchedCount) functions; raise limit, or narrow with nameContains or unnamedOnly, for the rest."
        return MCPFunctionsResponse(
            functions: list.functions.map(MCPFunctionInfo.init),
            matchedCount: list.matchedCount,
            isComplete: list.isComplete,
            note: note,
            error: nil
        )
    }

    /// Disassembles one function of an image, read from its arm64 machine code, into the annotated text swift-section disassemble prints.
    /// The first line is the heading: the function's name, its image, start address, size and where the name came from. A function nothing names is headed by its address, image and size and by who calls it or where its address is taken — (no name; only called from -[NSCache initWithName:]), (no name; address taken in -[NSOperation start]). Then one line per instruction: address, mnemonic, operands.
    /// The operands stay as Capstone prints them, every address included; names go into a comment after ';' at the end of the line. A call's or a branch's target is named first: a function's name, or name+0x10 inside it, or the function a stub leads to. A branch inside this function, or into a function nothing names, adds no comment: its address, which can be passed back as address, is in the operands. Every other address an instruction makes — a class, a selector, a string, a pointer slot, a variable — is explained in the comment too, as is an Objective-C message send's method. Data inside the code prints as .long.
    /// Pass compact true for a text about 30% shorter that keeps every name but a repeated selector stub's: each line starts with the instruction's offset into the function (+0x1c) instead of its address, no column is padded, a branch inside the function goes to its offset, and a message send's comment names the method without repeating the stub's name. An offset is not an address: to pass one back as address, add it to the heading's start.
    /// - Parameter windowIdentifier: The window identifier obtained from listWindows
    /// - Parameter imagePath: Full path of the image the function is in. Give it or imageName.
    /// - Parameter imageName: Short name of that image (Foundation, libobjc.A). Give it or imagePath.
    /// - Parameter address: An unslid address anywhere in the function, hexadecimal (0x…). Give it or name, not both.
    /// - Parameter name: The function's whole name, equal to it as the image spells it (-[NSOperation start], _CFRelease, a mangled Swift name) or as it prints demangled (Foundation.Data.init(_:)) — containing it is not enough. When several functions share the name, the error lists their addresses: pick one with address. Give it or address, not both.
    /// - Parameter compact: Print the compact text, the one swift-section disassemble --compact prints: each line starts with the instruction's offset into the function (+0x1c), one space between the fields, a branch inside the function goes to its offset and a target outside it keeps its address, and a message send's comment names the method alone. Every other name the aligned text prints stays. False when not given.
    @MCPTool(hints: [.readOnly])
    func disassemble(windowIdentifier: String, imagePath: String? = nil, imageName: String? = nil, address: String? = nil, name: String? = nil, compact: Bool? = nil) async throws -> MCPDisassembleResponse {
        let engine = try await documentProvider.documentContext(forIdentifier: windowIdentifier).runtimeEngine
        let selector: RuntimeFunctionSelector
        switch (address, name) {
        case (let address?, nil):
            selector = .address(try Self.parseAddress(address))
        case (nil, let name?):
            selector = .name(name)
        case (nil, nil):
            throw MCPBridgeError.operationFailed("Pick the function with address or name.")
        case (_?, _?):
            throw MCPBridgeError.operationFailed("Pick the function with address or name, not both.")
        }
        let functionImagePath = try await functionImagePath(imagePath: imagePath, imageName: imageName, engine: engine)
        let style: RuntimeDisassemblyTextStyle = compact == true ? .compact : .aligned
        return MCPDisassembleResponse(try await engine.disassembly(of: selector, inImageAt: functionImagePath, style: style))
    }

    /// The one image a function tool names, loaded.
    private func functionImagePath(imagePath: String?, imageName: String?, engine: RuntimeEngine) async throws -> String {
        guard let path = try await crossReferenceImagePath(imagePath: imagePath, imageName: imageName, engine: engine) else {
            throw MCPBridgeError.operationFailed("Name the image with imagePath or imageName.")
        }
        return path
    }

    /// An unslid address a tool takes, as a hexadecimal string with or
    /// without `0x`.
    private static func parseAddress(_ text: String) throws -> UInt64 {
        let digits = text.lowercased().hasPrefix("0x") ? text.dropFirst(2) : Substring(text)
        guard let address = UInt64(digits, radix: 16) else {
            throw MCPBridgeError.operationFailed("'\(text)' is not a hexadecimal address.")
        }
        return address
    }

    /// What a cross-reference query found within `timeLimit`.
    struct CrossReferenceOutcome: Sendable {
        let references: [RuntimeCrossReference]
        let isComplete: Bool
        let didRunOutOfTime: Bool
    }

    /// Runs `query`, keeping what its progress reports carry, and answers
    /// with those once `timeLimit` passes: the query is then cancelled, which
    /// stops the scan where it runs, and the images it finished stay cached
    /// for the next call.
    static func references(
        within timeLimit: Duration,
        _ query: @escaping @Sendable (_ reportProgress: @escaping @Sendable (RuntimeCrossReferenceQueryProgress) async -> Void) async throws -> RuntimeCrossReferenceQueryResult
    ) async throws -> CrossReferenceOutcome {
        let collected = CollectedReferences()
        return try await withThrowingTaskGroup(of: CrossReferenceOutcome?.self) { group in
            group.addTask {
                let result = try await query { progress in await collected.append(progress.references) }
                return CrossReferenceOutcome(references: result.references, isComplete: result.isComplete, didRunOutOfTime: false)
            }
            group.addTask {
                try await Task.sleep(for: timeLimit)
                return nil
            }
            defer { group.cancelAll() }
            if let finished = try await group.next() ?? nil {
                return finished
            }
            return CrossReferenceOutcome(references: await collected.references, isComplete: false, didRunOutOfTime: true)
        }
    }

    private actor CollectedReferences {
        private(set) var references: [RuntimeCrossReference] = []

        func append(_ more: [RuntimeCrossReference]) {
            references += more
        }
    }

    private static func response(subject: String, outcome: CrossReferenceOutcome, timeLimit: Duration) -> MCPCrossReferencesResponse {
        let note: String? = if outcome.didRunOutOfTime {
            "Stopped after \(timeLimit.components.seconds) seconds with the references of the images scanned so far. Those images are cached: call again with the same arguments to continue with the rest."
        } else if !outcome.isComplete {
            "The limit was reached; raise it, or narrow the scope, for the rest."
        } else {
            nil
        }
        return MCPCrossReferencesResponse(
            subject: subject,
            references: outcome.references.map { MCPCrossReferenceInfo(RuntimeCrossReferenceRow($0)) },
            isComplete: outcome.isComplete,
            note: note,
            error: nil
        )
    }

    /// The one image a cross-reference tool names, loaded; `nil` when it
    /// names none.
    private func crossReferenceImagePath(imagePath: String?, imageName: String?, engine: RuntimeEngine) async throws -> String? {
        guard imagePath != nil || imageName != nil else { return nil }
        return try await resolveImagePaths(requestImagePath: imagePath, requestImageName: imageName, selectedImagePath: nil, engine: engine).sorted().first
    }

    private func crossReferenceType(named typeName: String, imagePath: String?, selectedImagePath: String?, engine: RuntimeEngine) async throws -> RuntimeObject? {
        for path in try await resolveImagePaths(requestImagePath: imagePath, requestImageName: nil, selectedImagePath: selectedImagePath, engine: engine).sorted() {
            if let object = findObject(named: typeName, in: try await engine.objects(in: path)) { return object }
        }
        return nil
    }

    private func crossReferenceSubject(_ target: String, isSelector: Bool, imagePath: String?, selectedImagePath: String?, engine: RuntimeEngine) async throws -> RuntimeCrossReferenceSubject {
        try await RuntimeCrossReferenceTargetResolution.subject(forTarget: target, isSelector: isSelector, imagePath: imagePath, engine: engine) { typeName in
            try await self.crossReferenceType(named: typeName, imagePath: imagePath, selectedImagePath: selectedImagePath, engine: engine)
        }
    }

    private func crossReferenceScope(_ scope: String?, imagePath: String?) throws -> RuntimeCrossReferenceScope {
        switch scope {
        case nil, "indexed":
            return .indexedImages
        case "image":
            guard let imagePath else { throw MCPBridgeError.operationFailed("scope \"image\" scans the image imagePath or imageName names; name one.") }
            return .image(path: imagePath)
        case let other?:
            throw MCPBridgeError.operationFailed("scope is \"indexed\" or \"image\", not \"\(other)\".")
        }
    }

    private static func description(of subject: RuntimeCrossReferenceSubject) -> String {
        switch subject {
        case .function(let imagePath, let address):
            "0x\(String(address, radix: 16)) in \((imagePath as NSString).lastPathComponent)"
        case .member(let member):
            member.kind.isObjC ? "\(member.isStatic ? "+" : "-")[\(member.object.displayName) \(member.name)]" : "\(member.object.displayName).\(member.name)"
        case .selector(let selector):
            selector
        }
    }

    // MARK: - Private Helpers

    private func resolveImagePaths(
        requestImagePath: String?,
        requestImageName: String?,
        selectedImagePath: String?,
        engine: RuntimeEngine
    ) async throws -> Set<String> {
        if let imagePath = requestImagePath {
            let isLoaded: Bool
            do {
                isLoaded = try await engine.isImageLoaded(path: imagePath)
            } catch {
                throw MCPBridgeError.operationFailed("Failed to check image status for '\(imagePath)': \(error.localizedDescription)")
            }
            if !isLoaded {
                do {
                    try await engine.loadImage(at: imagePath)
                    #log(.info,"Auto-loaded image at path: \(imagePath)")
                } catch {
                    throw MCPBridgeError.imageLoadFailed(path: imagePath, reason: error.localizedDescription)
                }
            }
            return [imagePath]
        }
        if let imageName = requestImageName {
            // First check already-loaded images by short name
            let paths = await resolveImageName(imageName, engine: engine)
            if !paths.isEmpty {
                return paths
            }
            // Resolve full path from dyld image list
            let fullPath = await resolveImageNameFromImageList(imageName, engine: engine)
            if let fullPath {
                let isLoaded: Bool
                do {
                    isLoaded = try await engine.isImageLoaded(path: fullPath)
                } catch {
                    throw MCPBridgeError.operationFailed("Failed to check image status for '\(fullPath)': \(error.localizedDescription)")
                }
                if !isLoaded {
                    do {
                        try await engine.loadImage(at: fullPath)
                        #log(.info,"Auto-loaded image at path: \(fullPath)")
                    } catch {
                        throw MCPBridgeError.imageLoadFailed(path: fullPath, reason: error.localizedDescription)
                    }
                }
                return [fullPath]
            }
            // Not found in image list — last resort: try loading by name as a direct path
            do {
                try await engine.loadImage(at: imageName)
                #log(.info,"Auto-loaded image at path: \(imageName)")
            } catch {
                #log(.info,"Could not load '\(imageName)' as a direct path: \(error)")
            }
            let retryPaths = await resolveImageName(imageName, engine: engine)
            if retryPaths.isEmpty {
                throw MCPBridgeError.imageNotFound(name: imageName)
            }
            return retryPaths
        }
        if let selectedImagePath {
            return [selectedImagePath]
        }
        let loadedPaths = await engine.loadedImagePaths
        if loadedPaths.isEmpty {
            throw MCPBridgeError.noImagesLoaded
        }
        return loadedPaths
    }

    private func resolveImageNameFromImageList(_ imageName: String, engine: RuntimeEngine) async -> String? {
        let allImages = await engine.imageList
        let nameLowercased = imageName.lowercased()
        // Exact name match (without extension)
        if let match = allImages.first(where: { path in
            let lastComponent = (path as NSString).lastPathComponent
            let nameWithoutExtension = (lastComponent as NSString).deletingPathExtension
            return nameWithoutExtension.lowercased() == nameLowercased
        }) {
            return match
        }
        // Fallback: substring match
        return allImages.first(where: { path in
            let lastComponent = (path as NSString).lastPathComponent
            return lastComponent.lowercased().contains(nameLowercased)
        })
    }

    private func resolveImageName(_ imageName: String, engine: RuntimeEngine) async -> Set<String> {
        let loadedPaths = await engine.loadedImagePaths
        let nameLowercased = imageName.lowercased()
        let matched = loadedPaths.filter { path in
            let lastComponent = (path as NSString).lastPathComponent
            let nameWithoutExtension = (lastComponent as NSString).deletingPathExtension
            return nameWithoutExtension.lowercased() == nameLowercased
        }
        if !matched.isEmpty {
            return matched
        }
        // Fallback: try substring match
        return loadedPaths.filter { path in
            let lastComponent = (path as NSString).lastPathComponent
            return lastComponent.lowercased().contains(nameLowercased)
        }
    }

    private func generationOptions() async -> RuntimeObjectInterface.GenerationOptions {
        var options = RuntimeObjectInterface.GenerationOptions.mcp
        // Resolve the dependency on the main actor rather than on this one.
        // `\.settings` builds its live value behind `MainActor.assumeIsolated`,
        // so resolving it from this actor's executor would abort the process
        // whenever this is the first access to the key. Resolving inside the
        // hop keeps `withDependencies` overrides working: `MainActor.run` stays
        // in the same task, so the task-local dependency context carries over.
        options.transformer = await MainActor.run {
            @Dependency(\.settings) var settings
            return settings.transformer
        }
        return options
    }

    private nonisolated func flattenObjects(_ objects: [RuntimeObject]) -> [RuntimeObject] {
        var result: [RuntimeObject] = []
        func collect(_ objects: [RuntimeObject]) {
            for obj in objects {
                result.append(obj)
                if !obj.children.isEmpty {
                    collect(obj.children)
                }
            }
        }
        collect(objects)
        return result
    }

    private func findObject(named name: String, in objects: [RuntimeObject]) -> RuntimeObject? {
        for object in objects {
            if object.name == name || object.displayName == name {
                return object
            }
            if let found = findObject(named: name, in: object.children) {
                return found
            }
        }
        return nil
    }

    /// The object `findObject(named:in:)` finds, then every Swift extension and conformance entry
    /// in `objects` with its `name`, depth first; empty when the name finds nothing. An image
    /// lists a C-imported type and its own extensions and conformances of it under the type's name,
    /// and a type of another module as an extension entry and a conformance entry of one name
    /// (proposal `c-imported-type-filter`); `typeInterface` and `memberAddresses` answer for all of
    /// them. An Objective-C class and a protocol of one name are never joined.
    private func objectEntries(named name: String, in objects: [RuntimeObject]) -> [RuntimeObject] {
        guard let object = findObject(named: name, in: objects) else { return [] }
        var entries = [object]
        func collect(_ candidates: [RuntimeObject]) {
            for candidate in candidates {
                switch candidate.kind {
                case .swift(.extension), .swift(.conformance):
                    if candidate.name == object.name, candidate != object {
                        entries.append(candidate)
                    }
                default:
                    break
                }
                collect(candidate.children)
            }
        }
        collect(objects)
        return entries
    }

    /// One entry's text as it is, several entries' texts with a blank line between them, and `nil`
    /// when the engine printed none.
    private static func joinedInterfaceText(_ interfaceTexts: [String]) -> String? {
        guard interfaceTexts.count > 1 else { return interfaceTexts.first }
        return interfaceTexts
            .map { $0.trimmingCharacters(in: .newlines) }
            .joined(separator: "\n\n") + "\n"
    }
}
