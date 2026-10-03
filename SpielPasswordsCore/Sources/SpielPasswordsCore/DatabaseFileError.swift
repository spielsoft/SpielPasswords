/// Everything that can go wrong reading a database file.
public enum DatabaseFileError: Error, Equatable {
    case notADatabase
    case unsupportedVersion(UInt16)
    case unsupportedKDF(UInt8)
    case corrupted
    case wrongPassword
    case dataKeyRejected
    /// A file being merged belongs to a different database (its header UUID differs).
    case differentDatabase
}
