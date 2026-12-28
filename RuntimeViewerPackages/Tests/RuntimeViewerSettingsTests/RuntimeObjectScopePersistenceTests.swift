import Foundation
import RuntimeViewerCore
import Testing

@testable import RuntimeViewerSettings

/// The stored form of a Filter Scope (`RuntimeObjectScope`'s `Codable`
/// conformance): the global scope, and each image's own of an earlier build.
@Suite("RuntimeObjectScope persistence")
struct RuntimeObjectScopePersistenceTests {
    @Test("a scope comes back from its stored form unchanged")
    func scopeRoundTrips() throws {
        var scope = RuntimeObjectScope()
        scope.toggleKind(.swift(.type(.struct)))
        scope[.notExported] = .exclude
        scope[.generic] = .only

        let decodedScope = try JSONDecoder().decode(RuntimeObjectScope.self, from: JSONEncoder().encode(scope))

        #expect(decodedScope == scope)
    }

    @Test("the empty scope stores nothing")
    func emptyScopeStoresNothing() throws {
        let data = try JSONEncoder().encode(RuntimeObjectScope())

        #expect(String(decoding: data, as: UTF8.self) == "{}")
        #expect(try JSONDecoder().decode(RuntimeObjectScope.self, from: data) == RuntimeObjectScope())
    }

    @Test("kinds are stored as the ones left out, so that a kind added later is let in")
    func kindsAreStoredAsTheOnesLeftOut() throws {
        var scope = RuntimeObjectScope()
        scope.toggleKind(.c(.union))

        let storedObject = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(scope)) as? [String: Any])
        let storedKinds = try #require(storedObject["excludedKinds"] as? [Any])

        #expect(storedKinds.count == 1)
        let decodedScope = try JSONDecoder().decode(RuntimeObjectScope.self, from: JSONSerialization.data(withJSONObject: storedObject))
        #expect(decodedScope.includedKinds == RuntimeObjectScope.allRepresentableKinds.subtracting([.c(.union)]))
    }

    @Test("a kind, a property or a state this release does not know costs only that entry")
    func unknownEntriesCostOnlyThemselves() throws {
        let unionKind = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode([RuntimeObjectKind.c(.union)])) as? [Any])
        let storedObject: [String: Any] = [
            "excludedKinds": unionKind + [["kindFromALaterRelease": [String: Any]()]],
            "propertyStates": [
                "notExported": "exclude",
                "propertyFromALaterRelease": "only",
                "generic": "stateFromALaterRelease",
            ],
        ]

        let decodedScope = try JSONDecoder().decode(RuntimeObjectScope.self, from: JSONSerialization.data(withJSONObject: storedObject))

        var expectedScope = RuntimeObjectScope()
        expectedScope.toggleKind(.c(.union))
        expectedScope[.notExported] = .exclude
        #expect(decodedScope == expectedScope)
    }
}
