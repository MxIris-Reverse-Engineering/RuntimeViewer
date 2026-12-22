/// Thin official-build bridge to the private `MachOExclaveKit` package.
///
/// Open-source builds compile without the `MachOExclaveKit` trait:
/// ``isAvailable`` is `false` and no ExclaveCore bundle unpacking or
/// ExclaveKit shared cache discovery runs.
public enum RuntimeExclaveKit {
    /// Whether this build carries the private `MachOExclaveKit` capability.
    public static var isAvailable: Bool {
        #if MachOExclaveKit
        true
        #else
        false
        #endif
    }
}
