import CryptoKit
import Foundation
import SpielPasswordsCore

/// Coordinated reads and writes of the database file (`DESIGN.md` → Sync and conflicts).
///
/// A session remembers a digest of the bytes it last read or wrote (`SHA256.Digest`, not a
/// secret and not the content). A save compares the file's digest with it to learn whether
/// anything was written elsewhere since, and absorbs the file first if so.
enum DatabaseFileAccess {
    nonisolated static func read(_ url: URL) throws -> Data {
        var coordinationError: NSError?
        var result: Result<Data, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(
            readingItemAt: url, options: [], error: &coordinationError
        ) { readURL in
            result = Result { try Data(contentsOf: readURL) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }

    // MARK: Files iCloud has not downloaded

    /// Whether the file at `url` is in iCloud with no local contents yet
    /// (`ubiquitousItemDownloadingStatus` is `.notDownloaded`, as for a file iOS or "Optimize
    /// Mac Storage" has evicted). Only metadata is asked for, so this never waits for a
    /// download, and it is false for a file that is not in iCloud or whose state cannot be
    /// read. A coordinated read of such a file waits for the download; callers that must not
    /// wait ask first and start the download themselves (`startDownload(of:)`).
    nonisolated static func isAwaitingDownload(_ url: URL) -> Bool {
        var fresh = url  // The URL caches resource values; ask again each time.
        fresh.removeAllCachedResourceValues()
        let values = try? fresh.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
        return values?.ubiquitousItemDownloadingStatus == .notDownloaded
    }

    /// Asks iCloud to download the file. Returns at once; the download goes on in the
    /// background (`isAwaitingDownload(_:)` turns false when it is done).
    nonisolated static func startDownload(of url: URL) throws {
        try FileManager.default.startDownloadingUbiquitousItem(at: url)
    }

    /// Why iCloud's last attempt to download the file failed, if it did.
    nonisolated static func downloadError(of url: URL) -> Error? {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        return (try? fresh.resourceValues(forKeys: [.ubiquitousItemDownloadingErrorKey]))?
            .ubiquitousItemDownloadingError
    }

    nonisolated static func digest(of data: Data) -> SHA256.Digest {
        SHA256.hash(data: data)
    }

    // MARK: Writability

    /// Whether a save would be allowed to replace the file. A save writes a new file and
    /// swaps it in (`replaceContents`), so the file's own permissions are not enough.
    enum Writability: Equatable, Sendable {
        case writable
        case notWritable(NotWritableReason)
    }

    enum NotWritableReason: Equatable, Sendable {
        /// This account may not change the file.
        case file
        /// This account may not replace files in the file's folder (known from a failed save).
        case folder
        /// The folder has the sticky bit (as `/Users/Shared` does), which lets only a file's
        /// owner (or the folder's owner) replace or remove it, and the file is someone else's.
        case stickyFolder
        /// The disk the file is on is read-only.
        case volume

        /// Fits "Read-only: <reason>." in the banner.
        var message: String {
            #if os(iOS)
            switch self {
            case .file: "SpielPasswords does not have permission to change the file"
            case .folder: "the file's location does not let SpielPasswords replace the file"
            case .stickyFolder: "the file's folder is shared, and only the owner of a file in it can replace the file"
            case .volume: "the storage the file is on is read-only"
            }
            #else
            switch self {
            case .file: "this account does not have permission to change the file"
            case .folder: "this account does not have permission to replace files in the file's folder"
            case .stickyFolder: "the file's folder is shared, and only the owner of a file in it can replace the file"
            case .volume: "the disk the file is on is read-only"
            }
            #endif
        }
    }

    /// Checks, without writing anything, whether this account may save to the file at `url`:
    /// - `access(2)` with `W_OK` on the file (it honours permission bits, ACLs, immutable
    ///   flags, and read-only volumes), and
    /// - on the Mac, if the folder has the sticky bit, that the file belongs to this account
    ///   (or the folder does, or this is root), because otherwise the swap is refused.
    /// On iOS only the first check applies. The app's files are in its own container or
    /// come from the document picker, so there are no shared sticky folders and no other
    /// accounts to compare with; `access` is the answer the sandbox gives without writing,
    /// and a write probe would have to write to the user's file.
    /// The folder is not tested with `access`: the sandbox grants the app the file only, so
    /// such a test would fail for every database. Whether the folder allows replacing the
    /// file shows up as a permission error on save (`isPermissionError`), which makes the
    /// session read-only with the `.folder` reason. A file that does not exist, a folder
    /// that cannot be `stat`ed (taken as not sticky), or any other error counts as writable:
    /// a missing file is the file banner's business, and a save that fails says why itself.
    nonisolated static func writability(of url: URL) -> Writability {
        let path = url.path
        if access(path, W_OK) != 0 {
            switch errno {
            case EACCES, EPERM: return .notWritable(.file)
            case EROFS: return .notWritable(.volume)
            default: return .writable
            }
        }
        #if os(macOS)
        var folderInfo = stat()
        var fileInfo = stat()
        guard stat(url.deletingLastPathComponent().path, &folderInfo) == 0,
            stat(path, &fileInfo) == 0
        else { return .writable }
        let me = getuid()
        if folderInfo.st_mode & mode_t(S_ISVTX) != 0, me != 0, fileInfo.st_uid != me,
            folderInfo.st_uid != me
        {
            return .notWritable(.stickyFolder)
        }
        #endif
        return .writable
    }

    /// Whether `error` says the account may not write (as opposed to a read, absorb, or
    /// disk failure): the save that raised it should put the session in read-only mode.
    nonisolated static func isPermissionError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain,
            [NSFileWriteNoPermissionError, NSFileWriteVolumeReadOnlyError].contains(nsError.code)
        {
            return true
        }
        if nsError.domain == NSPOSIXErrorDomain,
            [EACCES, EPERM, EROFS].contains(Int32(nsError.code))
        {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return isPermissionError(underlying)
        }
        return false
    }

    // MARK: Absorbing what is on disk

    /// Takes the file's bytes into `vault` if they differ from the ones whose digest is
    /// `knownDigest` (those were absorbed already; `nil` means nothing was, so the bytes are
    /// always absorbed). Returns the digest of `data`, which is now what the vault has
    /// absorbed. Throws what `Vault.absorb(fileData:)` throws, leaving the vault as it was.
    /// The one place a changed file is merged in: saving uses it, and so can anything that
    /// notices a change.
    nonisolated static func absorbIfChanged(
        _ data: Data, into vault: inout Vault, since knownDigest: SHA256.Digest?
    ) throws -> SHA256.Digest {
        let fresh = digest(of: data)
        if fresh != knownDigest { _ = try vault.absorb(fileData: data) }
        return fresh
    }

    /// Reads the file (coordinated) and returns a copy of `vault` with it absorbed if it
    /// changed, and the digest of the bytes read. For callers that do not write.
    nonisolated static func absorbFromDisk(
        _ vault: Vault, knownDigest: SHA256.Digest?, at url: URL
    ) throws -> (vault: Vault, digest: SHA256.Digest) {
        let data = try read(url)
        var copy = vault
        let fresh = try absorbIfChanged(data, into: &copy, since: knownDigest)
        return (copy, fresh)
    }

    // MARK: iCloud conflict versions

    /// What a look at the file's unresolved conflict versions found
    /// (`scanConflicts(_:at:)`).
    struct ConflictScan: Sendable {
        /// A version whose bytes were read and merged cleanly into a copy of the vault.
        struct Absorbable: Sendable {
            /// The version's own file (`NSFileVersion.url`), to find it again when resolving.
            let url: URL
            let data: Data
        }

        var absorbable: [Absorbable] = []
        /// Why each version that could not be read or merged was skipped (see
        /// `conflictReason(for:)`). Those versions stay unresolved.
        var failures: [String] = []
    }

    /// Looks at the file's unresolved conflict versions (`NSFileVersion`; none for a file
    /// that is not in iCloud). Each version's bytes are read (coordinated) and merged into a
    /// copy of `vault` as a trial; nothing is written and nothing is resolved here.
    nonisolated static func scanConflicts(_ vault: Vault, at url: URL) -> ConflictScan {
        var scan = ConflictScan()
        for version in NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? [] {
            do {
                let data = try read(version.url)
                var trial = vault
                _ = try trial.absorb(fileData: data, adoptingHeader: false)
                scan.absorbable.append(ConflictScan.Absorbable(url: version.url, data: data))
            } catch {
                scan.failures.append(conflictReason(for: error))
            }
        }
        return scan
    }

    /// Fits "A conflicting copy of this database could not be merged: <reason>."
    nonisolated static func conflictReason(for error: Error) -> String {
        switch error as? DatabaseFileError {
        case .notADatabase, .corrupted: "it is damaged"
        case .unsupportedVersion, .unsupportedKDF:
            "it was saved by a newer version of SpielPasswords"
        case .differentDatabase: "it belongs to a different database"
        case .dataKeyRejected: "it was not made with this database's key"
        case .wrongPassword, nil: "it could not be read"
        }
    }

    /// Marks the versions in `absorbed` (by `ConflictScan.Absorbable.url`) resolved, and,
    /// only when no unresolved version is left that is not among them, removes the other
    /// versions too (`removeOtherVersionsOfItem`). Call it only after the merge of exactly
    /// those versions was saved. A version that arrived since the scan, or one that was
    /// skipped, is not in `absorbed` and is left alone. Runs in a coordinated write, as
    /// Apple's guidance for resolving conflicts says.
    nonisolated static func resolveConflicts(absorbed: Set<URL>, at url: URL) throws {
        var coordinationError: NSError?
        var failure: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(
            writingItemAt: url, options: [], error: &coordinationError
        ) { fileURL in
            let unresolved = NSFileVersion.unresolvedConflictVersionsOfItem(at: fileURL) ?? []
            var allAbsorbed = true
            for version in unresolved {
                if absorbed.contains(version.url) {
                    version.isResolved = true
                } else {
                    allAbsorbed = false
                }
            }
            guard allAbsorbed else { return }
            do { try NSFileVersion.removeOtherVersionsOfItem(at: fileURL) } catch { failure = error }
        }
        if let coordinationError { throw coordinationError }
        if let failure { throw failure }
    }

    // MARK: Saving

    enum SaveResult {
        /// The file holds the vault, confirmed by reading it back. `digest` is that of the
        /// file's bytes. `permissionsKept` is false if the original's mode could not be
        /// put back (see `replaceContents`).
        case saved(Vault, digest: SHA256.Digest, permissionsKept: Bool)
        /// The file could not be confirmed to hold the vault after two tries: something
        /// else kept replacing it. The vault holds the change anyway, so nothing typed is
        /// lost, and `digest` is that of the last file content absorbed into it.
        case unconfirmed(Vault, digest: SHA256.Digest)
    }

    /// One save, in one coordinated operation (`NSFileCoordinator`, `.forMerging`):
    /// 1. Read the file. If its digest differs from `knownDigest`, absorb it into a copy of
    ///    `vault` (an error aborts the save).
    /// 2. Apply `change` to the copy. It is applied again if step 4 sends us round.
    /// 3. Seal the copy and replace the file's contents (`replaceContents`).
    /// 4. Read the file back. If its digest is not that of what was written, a write from
    ///    elsewhere landed in between: go back to step 1 once, from `vault`. A second miss
    ///    gives `.unconfirmed`.
    ///
    /// Throws (the file is then whatever the failing step left, and `vault` is untouched in
    /// the caller): coordination, reading, absorbing, sealing, or writing failed.
    nonisolated static func save(
        _ vault: Vault, knownDigest: SHA256.Digest?, at url: URL,
        change: (inout Vault) -> Void
    ) throws -> SaveResult {
        try coordinatedUpdate(at: url) { fileURL in
            var lastRead: (vault: Vault, digest: SHA256.Digest)?
            var permissionsKept = true
            for _ in 0..<2 {
                let onDisk = try Data(contentsOf: fileURL)
                var candidate = vault
                let readDigest = try absorbIfChanged(onDisk, into: &candidate, since: knownDigest)
                change(&candidate)
                let sealed = try candidate.fileData()
                permissionsKept = try replaceContents(of: fileURL, with: sealed)
                let written = digest(of: sealed)
                if let back = try? Data(contentsOf: fileURL), digest(of: back) == written {
                    return .saved(candidate, digest: written, permissionsKept: permissionsKept)
                }
                lastRead = (candidate, readDigest)
            }
            let kept = lastRead!
            return .unconfirmed(kept.vault, digest: kept.digest)
        }
    }

    enum ReplaceOutcome {
        case written(digest: SHA256.Digest, permissionsKept: Bool)
        /// The file was not what the caller expected, or did not hold `data` when read back.
        /// Nothing the caller prepared from the old content should be trusted.
        case fileChanged
    }

    /// Replaces the file's contents with `data` only if the file's digest is `expected`,
    /// then reads it back to confirm. Used by the password change, whose bytes cannot be
    /// remade from a newer file without deriving the key again.
    nonisolated static func replaceIfUnchanged(
        _ data: Data, at url: URL, expecting expected: SHA256.Digest
    ) throws -> ReplaceOutcome {
        try coordinatedUpdate(at: url) { fileURL in
            guard digest(of: try Data(contentsOf: fileURL)) == expected else {
                return .fileChanged
            }
            let permissionsKept = try replaceContents(of: fileURL, with: data)
            let written = digest(of: data)
            guard let back = try? Data(contentsOf: fileURL), digest(of: back) == written else {
                return .fileChanged
            }
            return .written(digest: written, permissionsKept: permissionsKept)
        }
    }

    /// Runs `body` inside a coordinated write that may also read (`.forMerging`), so no
    /// coordinated reader or writer sees or makes a change in between.
    private nonisolated static func coordinatedUpdate<T>(
        at url: URL, _ body: (URL) throws -> T
    ) throws -> T {
        var coordinationError: NSError?
        var result: Result<T, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(
            writingItemAt: url, options: .forMerging, error: &coordinationError
        ) { fileURL in
            result = Result { try body(fileURL) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw CocoaError(.fileWriteUnknown) }
        return try result.get()
    }

    /// Puts `data` in the file at `url` so that a reader sees the old or the new content,
    /// never half of it, and an existing file keeps its permissions, group, and access
    /// control list. The data goes into a temporary file in the item-replacement directory,
    /// which is removed on every path. Before the swap the temporary file is given the
    /// original's mode and group (the group only where this account may set it), so the
    /// file is never in place with other permissions. `replaceItemAt` (default options,
    /// which keep the original's metadata, including the access control list and extended
    /// attributes) swaps it in. After the swap the original's mode and group are put back
    /// again if they differ, and the file is checked: if its mode is still not the
    /// original's, the result is false (the content was written and the swap is done).
    /// True otherwise, and for a new file. On iOS, which has no accounts or groups to keep,
    /// nothing is put back after the swap and the result is true. The owner becomes this
    /// account. A new file is moved into place and has the permissions any new file gets.
    /// Call it inside a coordinated write.
    @discardableResult
    nonisolated static func replaceContents(of url: URL, with data: Data) throws -> Bool {
        let fileManager = FileManager.default
        let directory = try fileManager.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url,
            create: true)
        defer { try? fileManager.removeItem(at: directory) }

        let temporary = directory.appendingPathComponent("database", isDirectory: false)
        var original = stat()
        let hasOriginal = stat(url.path, &original) == 0
        let mode = original.st_mode & 0o7777
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL, 0o666)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        if hasOriginal {
            // After the write, which clears set-id bits. The group only sticks if we may.
            _ = fchown(descriptor, uid_t.max, original.st_gid)
            _ = fchmod(descriptor, mode)
        }
        try handle.synchronize()
        try handle.close()

        guard hasOriginal else {
            try fileManager.moveItem(at: temporary, to: url)
            return true
        }
        _ = try fileManager.replaceItemAt(
            url, withItemAt: temporary, backupItemName: nil, options: [])
        #if os(macOS)
        _ = chmod(url.path, mode)
        _ = chown(url.path, uid_t.max, original.st_gid)  // Only succeeds if we may.
        var replaced = stat()
        return stat(url.path, &replaced) == 0 && replaced.st_mode & 0o7777 == mode
        #else
        // iOS has no accounts or groups to keep: the sandbox owns the file's permissions.
        return true
        #endif
    }

    /// Writes a database that is being made (`AppState.createDatabase`): the same
    /// replacement as a save, coordinated. If the user chose to replace a file in the save
    /// panel, that file's permissions stay.
    nonisolated static func write(_ data: Data, to url: URL) throws {
        var coordinationError: NSError?
        var failure: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(
            writingItemAt: url, options: .forReplacing, error: &coordinationError
        ) { writeURL in
            do { try replaceContents(of: writeURL, with: data) } catch { failure = error }
        }
        if let coordinationError { throw coordinationError }
        if let failure { throw failure }
    }

    enum PrivateWriteError: Error {
        /// The published file did not end up readable by its owner only; it was removed.
        case permissionsNotRestricted
    }

    /// Writes `data` to `url` so that nobody but the owner can read it at any moment, even
    /// if the app is killed half way: the data goes into a temporary file made `0600` by
    /// the `open` call itself, inside a private item-replacement directory, and is then
    /// published at `url` (replacing a file that is there, keeping nothing of its old
    /// permissions). The result's permissions are checked; if they are not `0600` the file
    /// is removed and `PrivateWriteError.permissionsNotRestricted` is thrown. The temporary
    /// directory is removed on every path.
    nonisolated static func writePrivately(_ data: Data, to url: URL) throws {
        let fileManager = FileManager.default
        let directory = try fileManager.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url,
            create: true)
        defer { try? fileManager.removeItem(at: directory) }

        let temporary = directory.appendingPathComponent("export", isDirectory: false)
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.synchronize()
        try handle.close()

        var coordinationError: NSError?
        var failure: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(
            writingItemAt: url, options: .forReplacing, error: &coordinationError
        ) { writeURL in
            do {
                if fileManager.fileExists(atPath: writeURL.path) {
                    _ = try fileManager.replaceItemAt(
                        writeURL, withItemAt: temporary, backupItemName: nil,
                        options: .usingNewMetadataOnly)
                } else {
                    try fileManager.moveItem(at: temporary, to: writeURL)
                }
            } catch { failure = error }
        }
        if let coordinationError { throw coordinationError }
        if let failure { throw failure }

        let permissions =
            try fileManager.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        guard permissions == 0o600 else {
            try? fileManager.removeItem(at: url)
            throw PrivateWriteError.permissionsNotRestricted
        }
    }
}
