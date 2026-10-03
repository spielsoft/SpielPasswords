import CryptoKit
import Foundation

/// The one object the app holds while a database is unlocked (slice C11).
///
/// It owns the file header, the data key, and the `Database`, so the app never touches
/// crypto or editing rules. A struct with mutating methods, so an `@Observable` model can
/// hold it as a value and no actor annotation is needed in the core: it is `Sendable`.
///
/// Every throwing mutation either completes or leaves the vault exactly as it was.
public struct Vault: Sendable {
    /// The unlocked content. Change it only through `save`, `delete`, and `merge`.
    public private(set) var database: Database
    /// The data key, for the Keychain item behind Touch ID.
    public let dataKey: SymmetricKey
    /// This vault's own header: salt, iterations, and wrapped key for the current master
    /// password. Replaced only by `changePassword`.
    private(set) var header: FileHeader

    public var databaseID: UUID { header.databaseID }

    private init(database: Database, header: FileHeader, dataKey: SymmetricKey) {
        self.database = database
        self.header = header
        self.dataKey = dataKey
    }

    // MARK: Create and unlock

    /// A new, empty database with a new database UUID. Key-derivation iterations are
    /// calibrated to this machine (at least 600,000), which takes about a second.
    public static func create(password: String) throws -> Vault {
        try create(password: password, iterations: KeyDerivation.calibratedIterations())
    }

    /// `create` with an explicit iteration count, so tests do not pay for calibration.
    static func create(password: String, iterations: UInt32) throws -> Vault {
        let empty = Database(records: [], tombstones: [])
        let created = try DatabaseFile.create(
            database: empty, password: password, iterations: iterations, databaseID: UUID())
        let (header, _) = try FileHeader.parse(created.fileData)
        return Vault(database: empty, header: header, dataKey: created.dataKey)
    }

    /// Opens file bytes with the master password. Throws `DatabaseFileError`, for example
    /// `.wrongPassword` or `.corrupted`.
    public static func unlock(_ data: Data, password: String) throws -> Vault {
        let opened = try DatabaseFile.open(data, password: password)
        return Vault(database: opened.database, header: opened.header, dataKey: opened.dataKey)
    }

    /// Opens file bytes with a data key kept from an earlier unlock (Touch ID). A key that
    /// does not fit the file is `.dataKeyRejected`.
    public static func unlock(_ data: Data, dataKey: SymmetricKey) throws -> Vault {
        let opened = try DatabaseFile.open(data, dataKey: dataKey)
        return Vault(database: opened.database, header: opened.header, dataKey: dataKey)
    }

    // MARK: Reading

    public func search(_ query: String, scope: SearchScope) -> [Record] {
        database.search(query, scope: scope)
    }

    public func jsonExport(now: Date) -> Data {
        database.jsonExport(now: now)
    }

    // MARK: Editing

    public mutating func save(_ record: Record, now: Date) {
        database.save(record, now: now)
    }

    public mutating func delete(id: UUID, now: Date) {
        database.delete(id: id, now: now)
    }

    // MARK: Master password

    /// Changes the master password. `current` is checked against the header first: a wrong
    /// one throws `.wrongPassword` and nothing changes. The data key and database UUID stay
    /// the same, and new iterations are calibrated to this machine.
    public mutating func changePassword(current: String, new: String) throws {
        try changePassword(
            current: current, new: new, iterations: KeyDerivation.calibratedIterations())
    }

    /// `changePassword` with an explicit iteration count, for tests.
    mutating func changePassword(current: String, new: String, iterations: UInt32) throws {
        let changed = try DatabaseFile.changePassword(
            fileData(), old: current, new: new, iterations: iterations)
        header = changed.header
    }

    // MARK: Writing and merging

    /// The file bytes for the current state: the database sealed under the current header
    /// with a fresh nonce on every call.
    public func fileData() throws -> Data {
        try DatabaseFile.seal(database, header: header, dataKey: dataKey)
    }

    /// Merges another copy of this database (for example the version iCloud delivered)
    /// into this one. The other copy is opened with this vault's data key, so it works
    /// even if its master password was changed elsewhere. A file with another database
    /// UUID throws `.differentDatabase`, checked from the header before any decryption;
    /// other failures are what `DatabaseFile.open(_:dataKey:)` throws.
    public mutating func merge(remoteFileData: Data) throws {
        let (remoteHeader, _) = try FileHeader.parse(remoteFileData)
        guard remoteHeader.databaseID == databaseID else {
            throw DatabaseFileError.differentDatabase
        }
        let remote = try DatabaseFile.open(remoteFileData, dataKey: dataKey)
        database = database.merged(with: remote.database)
        // This vault keeps its own header. Whether to adopt the remote header after a
        // password change on another device is open until the sync phase.
    }
}
