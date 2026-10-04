import CryptoKit
import Foundation

/// The one object the app holds while a database is unlocked.
///
/// It owns the file header, the data key, and the `Database`, so the app never touches
/// crypto or editing rules. A struct with mutating methods, so an `@Observable` model can
/// hold it as a value and no actor annotation is needed in the core: it is `Sendable`.
///
/// Every throwing mutation either completes or leaves the vault exactly as it was.
public struct Vault: Sendable {
    /// The unlocked content. Change it only through `save`, `delete`, and `absorb`.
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

    /// The database UUID from a file's header alone, with no password and no decryption.
    /// Lets Open reject a file that is not a database before asking for a password. Header
    /// errors pass through: `.notADatabase`, `.unsupportedVersion`, `.unsupportedKDF`,
    /// `.corrupted`.
    public static func databaseID(ofFile data: Data) throws -> UUID {
        try FileHeader.parse(data).header.databaseID
    }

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

    /// Deletes several records in one change, so the app writes the file once.
    public mutating func delete(ids: Set<UUID>, now: Date) {
        database.delete(ids: ids, now: now)
    }

    public func recordUsingAccountName(_ name: String, excluding id: UUID?) -> Record? {
        database.recordUsingAccountName(name, excluding: id)
    }

    public var duplicateRecordIDs: Set<UUID> {
        database.duplicateRecordIDs
    }

    /// Adds copies of records, for a drag or paste from another database. The app writes
    /// the file once afterward. Returns the new ids.
    @discardableResult
    public mutating func insertCopies(of records: [Record], now: Date) -> [UUID] {
        database.insertCopies(of: records, now: now)
    }

    public func accountNameProblem(
        for record: Record, isNew: Bool, originalName: String
    ) -> AccountNameProblem? {
        database.accountNameProblem(for: record, isNew: isNew, originalName: originalName)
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

    /// Takes in the file as it now is on disk, which another device or account may have
    /// changed since this vault last read it. Returns whether the vault changed.
    ///
    /// 1. A file with another database UUID throws `.differentDatabase`, checked from the
    ///    header before any decryption.
    /// 2. The file is opened with this vault's data key, so it opens even after the master
    ///    password was changed elsewhere. Failures are what `DatabaseFile.open(_:dataKey:)`
    ///    throws: `.dataKeyRejected`, `.corrupted`, `.notADatabase`, and the other header
    ///    errors.
    /// 3. The file's records and tombstones are merged into this vault's.
    /// 4. If the file's header differs from this vault's, the vault adopts it. The data key
    ///    is the same (step 2 proved it), so the vault keeps working, and its next
    ///    `fileData()` is sealed under the file's master password.
    ///
    /// "Changed" means the merged content differs from this vault's own content, or the
    /// header was replaced (never, with `adoptingHeader: false`). Content is compared in
    /// merge's canonical form (sorted, with superseded entries dropped), so a vault whose
    /// lists are merely in another order than a merge returns, as after `save`, does not
    /// report a change for the file it just wrote. When the content is unchanged, this vault's `database` is left exactly as it
    /// was. Any throw leaves the whole vault as it was.
    ///
    /// With `adoptingHeader: false` (step 4 is skipped), the records are merged exactly the
    /// same, but this vault's header is kept and a file that differs only in its header
    /// counts as no change. Use it for an iCloud conflict version, which may have been
    /// written before a master-password change and so must not bring the old password back.
    /// Every check in steps 1 and 2 still applies.
    public mutating func absorb(fileData: Data, adoptingHeader: Bool = true) throws -> Bool {
        let (fileHeader, _) = try FileHeader.parse(fileData)
        guard fileHeader.databaseID == databaseID else {
            throw DatabaseFileError.differentDatabase
        }
        let remote = try DatabaseFile.open(fileData, dataKey: dataKey)

        // Nothing below throws, so the vault changes in full or not at all.
        let merged = database.merged(with: remote.database)
        let canonicalBefore = database.merged(with: Database(records: [], tombstones: []))
        var changed = false
        if merged != canonicalBefore {
            database = merged
            changed = true
        }
        if adoptingHeader, remote.header != header {
            header = remote.header
            changed = true
        }
        return changed
    }
}
