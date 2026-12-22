import Foundation
import Testing
import RuntimeViewerCore
import RuntimeViewerCrossReferences

/// Which workspaces are official builds (proposals `0134-cross-references-official-builds-only`,
/// `0138-kernelcache-support`, and `exclave-support`).
///
/// Official capabilities take their implementations from private packages behind
/// RuntimeViewerCore's opt-in traits (`SwiftDisassembler`, `MachOKernelCache`, and
/// `MachOExclaveKit`). The Debug, Distribution and Local workspaces contain the
/// `RuntimeViewerOfficialBuild` package, whose one job is to turn those traits on — traits merge
/// across the graph, so every target there links RuntimeViewerCore with all official capabilities.
/// `RuntimeViewer.xcworkspace`, the one anybody can build from the public sources, contains nothing
/// that turns them on, and so never resolves the private packages. Neither Xcode nor SwiftPM says
/// when a workspace changes sides, so this reads the workspaces, the manifests and the committed
/// lock files.
@Suite("Only the official workspaces build official capabilities")
struct OfficialBuildWorkspaceTests {
    static let officialWorkspaceNames = ["RuntimeViewer-Debug", "RuntimeViewer-Distribution", "RuntimeViewer-Local"]

    static let openSourceWorkspaceName = "RuntimeViewer"

    /// The workspaces whose `Package.resolved` is under version control; Local's is not.
    static let committedLockFileWorkspaceNames = ["RuntimeViewer-Debug", "RuntimeViewer-Distribution"]

    /// The packages of this repository that forward the trait to RuntimeViewerCore, so that
    /// `swift test --traits SwiftDisassembler` in each of them builds the analysis.
    static let forwardingPackageNames = ["RuntimeViewerPackages", "RuntimeViewerMCP", "RuntimeViewerCommandLine"]

    /// The packages of this repository whose `Package.resolved` is under version control, but for
    /// RuntimeViewerPackages: these tests run in it, and SwiftPM rewrites a root package's lock file
    /// before its tests run — with the trait on it pins swift-disassembler again — so they would read
    /// what SwiftPM wrote, not what is committed.
    static let packageLockFilePackageNames = ["RuntimeViewerCore", "RuntimeViewerCommandLine"]

    static let officialBuildPackageLocation = "group:RuntimeViewerOfficialBuild"

    static let officialTraitNames = ["SwiftDisassembler", "MachOKernelCache", "MachOExclaveKit"]

    static let privateCheckoutLocations = [
        "group:../swift-disassembler",
        "group:../MachOKernelCache",
        "group:../MachOExclaveKit",
    ]

    static let privatePackageIdentities = [
        "swift-disassembler",
        "machokernelcache",
        "machoexclavekit",
    ]

    static let swiftDisassemblerIdentity = "swift-disassembler"

    // MARK: - Official workspaces

    @Test("an official workspace contains the package that turns the trait on", arguments: officialWorkspaceNames)
    func debugDistributionAndLocalWorkspacesResolveSwiftDisassembler(_ workspaceName: String) throws {
        let memberLocations = try Self.memberLocations(ofWorkspaceNamed: workspaceName)
        #expect(memberLocations.contains(Self.officialBuildPackageLocation), "\(workspaceName).xcworkspace does not contain RuntimeViewerOfficialBuild, so it builds without official traits")
    }

    @Test("the Local workspace takes each private package from the checkout beside this one", arguments: privateCheckoutLocations)
    func localWorkspaceTakesPrivatePackagesFromTheirCheckouts(_ checkoutLocation: String) throws {
        let memberLocations = try Self.memberLocations(ofWorkspaceNamed: "RuntimeViewer-Local")
        #expect(memberLocations.contains(checkoutLocation))
    }

    /// RuntimeViewerCore's traits build the private capabilities; the other three packages' traits
    /// are the ones their own tests check RuntimeViewerCore's against, and in a workspace those
    /// packages are roots whose traits stay off unless this package turns them on.
    @Test("RuntimeViewerOfficialBuild depends on each local package with every official trait on", arguments: ["RuntimeViewerCore"] + forwardingPackageNames)
    func officialBuildPackageTurnsTheTraitsOn(_ packageName: String) throws {
        let manifest = try Self.manifestWithoutLineComments(ofPackageNamed: "RuntimeViewerOfficialBuild")
        for traitName in Self.officialTraitNames {
            let pattern = #"\.package\(\s*path:\s*"\.\./"# + packageName + #"",\s*traits:\s*\[[^\]]*""# + traitName + #""[^\]]*\]\s*\)"#
            #expect(manifest.range(of: pattern, options: .regularExpression) != nil, "RuntimeViewerOfficialBuild/Package.swift no longer turns \(packageName)'s \(traitName) trait on")
        }
    }

    /// Only whether the private package is pinned: which MachOSwiftSection it builds against is the
    /// workspace's own pin, which `UpdatePackagesScript.sh` moves without touching any package-level
    /// lock file, so comparing it with RuntimeViewerCore's would fail on the next update.
    /// Note: `machokernelcache` and `machoexclavekit` will be enforced here once all official
    /// workspaces' lock files pin them via `UpdatePackagesScript.sh`.
    @Test("an official workspace's committed lock file pins swift-disassembler", arguments: committedLockFileWorkspaceNames)
    func officialLockFilePinsSwiftDisassembler(_ workspaceName: String) throws {
        let workspacePins = try Self.pins(inLockFileAt: "\(workspaceName).xcworkspace/xcshareddata/swiftpm/Package.resolved")
        #expect(workspacePins[Self.swiftDisassemblerIdentity] != nil, "\(workspaceName) pins no \(Self.swiftDisassemblerIdentity), so release archives resolve whatever its branch holds")
    }

    /// SwiftPM fetches every package a lock file pins, also one that only a trait the build leaves
    /// off uses. A package-level lock file that pinned a private package would make `swift build`
    /// in that package fail for anyone without read access to it, so only the official workspaces'
    /// lock files pin them.
    @Test("a package-level lock file does not pin any private package", arguments: packageLockFilePackageNames)
    func packageLockFileDoesNotPinPrivatePackages(_ packageName: String) throws {
        let packagePins = try Self.pins(inLockFileAt: "\(packageName)/Package.resolved")
        for identity in Self.privatePackageIdentities {
            #expect(packagePins[identity] == nil, "\(packageName)/Package.resolved pins \(identity); without read access to it, `swift build` in \(packageName) fails")
        }
    }

    // MARK: - The open-source workspace

    @Test("the open-source workspace contains nothing that turns an official trait on")
    func theOpenSourceWorkspaceNeverResolvesOfficialPrivatePackages() throws {
        let memberLocations = try Self.memberLocations(ofWorkspaceNamed: Self.openSourceWorkspaceName)
        #expect(!memberLocations.contains(Self.officialBuildPackageLocation))
        for checkoutLocation in Self.privateCheckoutLocations {
            #expect(!memberLocations.contains(checkoutLocation))
        }

        // Every member either never names an official trait, or names it only to declare it or to
        // pass it on under the same trait: nothing turns it on by default.
        let memberPaths = memberLocations.compactMap { $0.hasPrefix("group:") ? String($0.dropFirst("group:".count)) : nil }
        #expect(memberPaths.contains("RuntimeViewerCore"), "the scan does not see RuntimeViewerCore among the members")
        for memberPath in memberPaths {
            let memberURL = PackageSourceScan.repositoryDirectoryURL.appendingPathComponent(memberPath, isDirectory: true)
            if memberPath.hasSuffix(".xcodeproj") {
                for fileURL in try Self.regularFiles(in: memberURL) {
                    let contents = (try? String(contentsOf: fileURL, encoding: .utf8)) ?? ""
                    for traitName in Self.officialTraitNames {
                        #expect(!contents.contains(traitName), "\(memberPath)/\(fileURL.lastPathComponent) names the \(traitName) trait")
                    }
                }
            } else if FileManager.default.fileExists(atPath: memberURL.appendingPathComponent("Package.swift").path) {
                let manifest = try Self.manifestWithoutLineComments(ofPackageAt: memberURL)
                for traitName in Self.officialTraitNames {
                    let unconditionalUses = Self.unconditionalTraitUses(inManifest: manifest, traitName: traitName)
                    #expect(unconditionalUses == 0, "\(memberPath)/Package.swift turns the \(traitName) trait on unconditionally (\(unconditionalUses) place(s))")
                }
            }
        }
    }

    // MARK: - Package tests

    @Test("a package of this repository declares every official trait and forwards it to RuntimeViewerCore", arguments: forwardingPackageNames)
    func packageForwardsTheTraits(_ packageName: String) throws {
        let manifest = try Self.manifestWithoutLineComments(ofPackageNamed: packageName)
        let coreDependencyBlock = try #require(
            Self.coreDependencyTraitsBlock(inManifest: manifest),
            "\(packageName) does not declare a traits list on ../RuntimeViewerCore"
        )
        for traitName in Self.officialTraitNames {
            let declaration = #"\.trait\(\s*name:\s*""# + traitName + #"",\s*description:"#
            #expect(manifest.range(of: declaration, options: .regularExpression) != nil, "\(packageName) declares no \(traitName) trait")
            let forwarding = #"\.trait\(\s*name:\s*""# + traitName + #"",\s*condition:\s*\.when\(\s*traits:\s*\[\s*""# + traitName + #""\s*\]\s*\)\s*\)"#
            #expect(coreDependencyBlock.range(of: forwarding, options: .regularExpression) != nil, "\(packageName) does not pass its \(traitName) trait on to RuntimeViewerCore")
        }
    }

    @Test("RuntimeViewerPackages' tests build official capabilities exactly when they are run with the traits")
    func packageTestsTakeTheTraitThroughForwarding() {
        #if SwiftDisassembler
        let crossReferencesTraitIsOn = true
        #else
        let crossReferencesTraitIsOn = false
        #endif
        #expect(RuntimeCrossReferences.isAvailable == crossReferencesTraitIsOn)

        #if MachOKernelCache
        let kernelCacheTraitIsOn = true
        #else
        let kernelCacheTraitIsOn = false
        #endif
        #expect(RuntimeKernelCache.isAvailable == kernelCacheTraitIsOn)

        #if MachOExclaveKit
        let exclaveKitTraitIsOn = true
        #else
        let exclaveKitTraitIsOn = false
        #endif
        #expect(RuntimeExclaveKit.isAvailable == exclaveKitTraitIsOn)
    }

    // MARK: - Reading

    private static func memberLocations(ofWorkspaceNamed workspaceName: String) throws -> [String] {
        let contentsURL = PackageSourceScan.repositoryDirectoryURL
            .appendingPathComponent("\(workspaceName).xcworkspace", isDirectory: true)
            .appendingPathComponent("contents.xcworkspacedata")
        let contents = try String(contentsOf: contentsURL, encoding: .utf8)
        let locationExpression = try NSRegularExpression(pattern: #"location\s*=\s*"([^"]*)""#)
        let range = NSRange(contents.startIndex..., in: contents)
        let locations = locationExpression.matches(in: contents, range: range).compactMap { match in
            Range(match.range(at: 1), in: contents).map { String(contents[$0]) }
        }
        #expect(!locations.isEmpty, "read no member of \(workspaceName).xcworkspace")
        return locations
    }

    private static func manifestWithoutLineComments(ofPackageNamed packageName: String) throws -> String {
        try manifestWithoutLineComments(ofPackageAt: PackageSourceScan.repositoryDirectoryURL.appendingPathComponent(packageName, isDirectory: true))
    }

    /// The manifest with every line that is only a comment left out. A comment after code stays, which
    /// is fine: the manifests put none on the lines the checks read, and URLs hold `//` too.
    private static func manifestWithoutLineComments(ofPackageAt packageURL: URL) throws -> String {
        let manifest = try String(contentsOf: packageURL.appendingPathComponent("Package.swift"), encoding: .utf8)
        return manifest
            .split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
    }

    /// Extracts the balanced `[...]` traits list of `.package(path: "../RuntimeViewerCore", traits: [...])`.
    private static func coreDependencyTraitsBlock(inManifest manifest: String) -> String? {
        let prefixPattern = #"\.package\(\s*path:\s*"\.\./RuntimeViewerCore",\s*traits:\s*\["#
        guard let prefixRange = manifest.range(of: prefixPattern, options: .regularExpression) else {
            return nil
        }
        var depth = 1
        var cursor = prefixRange.upperBound
        while cursor < manifest.endIndex {
            let character = manifest[cursor]
            if character == "[" {
                depth += 1
            } else if character == "]" {
                depth -= 1
                if depth == 0 {
                    return String(manifest[prefixRange.lowerBound ... cursor])
                }
            }
            cursor = manifest.index(after: cursor)
        }
        return nil
    }

    /// How many times the manifest names `traitName` other than to declare it,
    /// to require it of a dependency, or to pass it on under the same trait.
    static func unconditionalTraitUses(inManifest manifest: String, traitName: String = "SwiftDisassembler") -> Int {
        var remainder = manifest
        let permittedForms = [
            #"\.product\(\s*name:\s*"[^"]+",\s*package:\s*""# + traitName + #"",\s*condition:\s*\.when\(\s*traits:\s*\[\s*""# + traitName + #""\s*\]\s*\)\s*\)"#,
            #"\.trait\(\s*name:\s*""# + traitName + #"",\s*description:"#,
            #"\.trait\(\s*name:\s*""# + traitName + #"",\s*condition:\s*\.when\(\s*traits:\s*\[\s*""# + traitName + #""\s*\]\s*\)\s*\)"#,
            #"\.when\(\s*traits:\s*\[\s*""# + traitName + #""\s*\]\s*\)"#,
        ]
        for permittedForm in permittedForms {
            remainder = remainder.replacingOccurrences(of: permittedForm, with: "", options: .regularExpression)
        }
        return remainder.components(separatedBy: "\"\(traitName)\"").count - 1
    }

    /// Each pin's identity and revision.
    private static func pins(inLockFileAt relativePath: String) throws -> [String: String] {
        let data = try Data(contentsOf: PackageSourceScan.repositoryDirectoryURL.appendingPathComponent(relativePath))
        let lockFile = try JSONDecoder().decode(LockFile.self, from: data)
        return Dictionary(lockFile.pins.map { ($0.identity, $0.state.revision) }, uniquingKeysWith: { first, _ in first })
    }

    private static func regularFiles(in directoryURL: URL) throws -> [URL] {
        guard let enumerator = FileManager.default.enumerator(at: directoryURL, includingPropertiesForKeys: [.isRegularFileKey]) else {
            return []
        }
        return enumerator.compactMap { $0 as? URL }.filter { fileURL in
            (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
                && fileURL.pathExtension != "resolved"
                && !fileURL.pathComponents.contains("xcuserdata")
        }
    }

    private struct LockFile: Decodable {
        struct Pin: Decodable {
            struct State: Decodable {
                let revision: String
            }

            let identity: String
            let state: State
        }

        let pins: [Pin]
    }
}

@Suite("The check for a trait turned on unconditionally")
struct OfficialBuildTraitUseScanTests {
    @Test("declaring, requiring and forwarding the trait are no unconditional use")
    func permittedFormsAreNotCounted() {
        let manifest = """
        traits: [
            .trait(
                name: "SwiftDisassembler",
                description: "Forwards it."
            ),
        ],
        .package(path: "../RuntimeViewerCore", traits: [.defaults, .trait(name: "SwiftDisassembler", condition: .when(traits: ["SwiftDisassembler"]))]),
        .product(name: "CrossReferenceAnalysis", package: "swift-disassembler", condition: .when(traits: ["SwiftDisassembler"])),
        .product(name: "MachOKernelCache", package: "MachOKernelCache", condition: .when(traits: ["MachOKernelCache"])),
        .product(name: "MachOExclaveKit", package: "MachOExclaveKit", condition: .when(traits: ["MachOExclaveKit"])),
        .product(name: "MachOExclaveKitTestingSupport", package: "MachOExclaveKit", condition: .when(traits: ["MachOExclaveKit"])),
        """
        #expect(OfficialBuildWorkspaceTests.unconditionalTraitUses(inManifest: manifest, traitName: "SwiftDisassembler") == 0)
        #expect(OfficialBuildWorkspaceTests.unconditionalTraitUses(inManifest: manifest, traitName: "MachOKernelCache") == 0)
        #expect(OfficialBuildWorkspaceTests.unconditionalTraitUses(inManifest: manifest, traitName: "MachOExclaveKit") == 0)
    }

    @Test("turning the trait on for a dependency, or by default, is counted")
    func unconditionalFormsAreCounted() {
        #expect(OfficialBuildWorkspaceTests.unconditionalTraitUses(inManifest: #".package(path: "../RuntimeViewerCore", traits: [.defaults, "SwiftDisassembler"])"#) == 1)
        #expect(OfficialBuildWorkspaceTests.unconditionalTraitUses(inManifest: #".default(enabledTraits: ["SwiftDisassembler"])"#) == 1)
        #expect(OfficialBuildWorkspaceTests.unconditionalTraitUses(inManifest: #".package(path: "../RuntimeViewerCore", traits: [.trait(name: "SwiftDisassembler")])"#) == 1)
        #expect(OfficialBuildWorkspaceTests.unconditionalTraitUses(inManifest: #".product(name: "MachOKernelCache", package: "MachOKernelCache")"#, traitName: "MachOKernelCache") > 0)
        #expect(OfficialBuildWorkspaceTests.unconditionalTraitUses(inManifest: #".product(name: "MachOExclaveKit", package: "MachOExclaveKit")"#, traitName: "MachOExclaveKit") > 0)
        #expect(OfficialBuildWorkspaceTests.unconditionalTraitUses(inManifest: #".product(name: "MachOExclaveKitTestingSupport", package: "MachOExclaveKit")"#, traitName: "MachOExclaveKit") > 0)
    }
}
