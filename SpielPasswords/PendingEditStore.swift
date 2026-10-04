#if os(macOS)
import Foundation
import SpielPasswordsCore

/// Where a pending edit (an edit open when the database locked) waits for the next unlock
/// (`DESIGN.md` → Unlock and lock). One sealed file per database, named by its UUID, in
/// `<Application Support>/PendingEdits/` of the app's container. The folder is private to
/// this Mac: no file coordination, and nothing syncs it. The core seals and opens the
/// bytes (`Vault.sealPendingEdit`, `Vault.openPendingEdit`); this type only moves them to
/// and from disk.
enum PendingEditStore {
    /// Seals `edit` with `vault`'s data key and writes it atomically, replacing any earlier
    /// file for this database. If anything fails, no file is left behind for this database,
    /// so an older edit cannot come back in place of the one that was lost.
    static func keep(_ edit: PendingEdit, in vault: Vault) throws {
        do {
            let sealed = try vault.sealPendingEdit(edit)
            let url = try fileURL(for: vault.databaseID, creatingFolder: true)
            try sealed.write(to: url, options: .atomic)
        } catch {
            discard(databaseID: vault.databaseID)
            throw error
        }
    }

    /// Reads and opens the pending edit for `vault`'s database, then deletes the file
    /// whatever happened: an edit that cannot be opened is not offered again. Nil when there
    /// is no file; throws when the file could not be read or opened.
    static func take(for vault: Vault) throws -> PendingEdit? {
        let url = try fileURL(for: vault.databaseID, creatingFolder: false)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        defer { try? FileManager.default.removeItem(at: url) }
        return try vault.openPendingEdit(Data(contentsOf: url))
    }

    /// Whether a pending edit file waits for this database. Reads nothing.
    static func exists(databaseID: UUID) -> Bool {
        guard let url = try? fileURL(for: databaseID, creatingFolder: false) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    /// Deletes the file for this database, if any. Failure is ignored: there is nothing
    /// more to do about a file that cannot be deleted.
    static func discard(databaseID: UUID) {
        guard let url = try? fileURL(for: databaseID, creatingFolder: false) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private static func fileURL(for databaseID: UUID, creatingFolder: Bool) throws -> URL {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil,
            create: true)
        let folder = support.appendingPathComponent("PendingEdits", isDirectory: true)
        if creatingFolder {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true)
        }
        return folder.appendingPathComponent("\(databaseID.uuidString).pending")
    }
}
#endif
