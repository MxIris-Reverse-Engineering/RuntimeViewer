import Foundation
import RuntimeViewerSettings

/// Kept whole or dropped whole: under the dictionary of an engine's images, a
/// scope that does not decode costs its own image and nothing more.
extension RuntimeObjectScope: LenientlyDecodable {
    public static func decodedLeniently(from jsonObject: Any, diagnostics: inout [String]) -> RuntimeObjectScope? {
        try? JSONDecoder.decodeFromJSONObject(RuntimeObjectScope.self, jsonObject)
    }
}
