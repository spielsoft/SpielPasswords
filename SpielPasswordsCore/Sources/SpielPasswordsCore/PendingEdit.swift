import CryptoKit
import Foundation

/// An edit in progress that the app keeps, encrypted, while the database is locked.
/// `draft` is the record as the owner left it; `isNew` says whether it was a
/// New Record not yet in the database.
public struct PendingEdit: Codable, Equatable, Sendable {
    public var draft: Record
    public var isNew: Bool

    public init(draft: Record, isNew: Bool) {
        self.draft = draft
        self.isNew = isNew
    }
}

/// The byte layout of a sealed pending edit, big-endian like `FileHeader`:
///
///     "SPPE"                      4 bytes
///     format version (UInt16)     2 bytes, = 1
///     database UUID               16 bytes
///     AES.GCM combined            nonce (12) + ciphertext + tag (16)
///
/// The ciphertext is the JSON of the `PendingEdit` (the same sorted-keys coder as the
/// database payload), sealed with the vault's data key. The 22 header bytes are the GCM
/// authenticated data, so a changed header byte fails like a changed ciphertext byte.
private enum PendingEditFormat {
    static let magic = Data("SPPE".utf8)
    static let currentVersion: UInt16 = 1
    static let headerLength = 4 + 2 + 16

    static func header(databaseID: UUID) -> Data {
        var out = magic
        out.append(contentsOf: [UInt8(currentVersion >> 8), UInt8(currentVersion & 0xFF)])
        withUnsafeBytes(of: databaseID.uuid) { out.append(contentsOf: $0) }
        return out
    }
}

extension Vault {
    /// Encrypts `edit` with this vault's data key, bound to this database's UUID. A fresh
    /// nonce on every call, so two seals of the same edit differ.
    public func sealPendingEdit(_ edit: PendingEdit) throws -> Data {
        let header = PendingEditFormat.header(databaseID: databaseID)
        let plaintext = try PayloadCoding.makeEncoder().encode(edit)
        let box = try AES.GCM.seal(
            plaintext, using: dataKey, nonce: AES.GCM.Nonce(), authenticating: header)
        // `combined` is nil only for a nonce that is not 12 bytes; `AES.GCM.Nonce()` is.
        guard let sealed = box.combined else { throw DatabaseFileError.corrupted }
        return header + sealed
    }

    /// Opens bytes made by `sealPendingEdit`. Checks, in order: length and magic
    /// (`.notADatabase`), version (`.unsupportedVersion`), database UUID
    /// (`.differentDatabase`, before any decryption), then GCM and decoding (`.corrupted`).
    /// Returns nothing unless every step succeeded.
    public func openPendingEdit(_ data: Data) throws -> PendingEdit {
        // Work on a zero-based copy: `data` may be a slice that does not start at zero.
        let bytes = Data(data)
        guard bytes.count >= PendingEditFormat.headerLength,
              bytes.prefix(PendingEditFormat.magic.count) == PendingEditFormat.magic
        else { throw DatabaseFileError.notADatabase }

        let version = UInt16(bytes[4]) << 8 | UInt16(bytes[5])
        guard version == PendingEditFormat.currentVersion else {
            throw DatabaseFileError.unsupportedVersion(version)
        }

        let header = bytes.prefix(PendingEditFormat.headerLength)
        let storedID = bytes[6..<22].withUnsafeBytes {
            UUID(uuid: $0.loadUnaligned(as: uuid_t.self))
        }
        guard storedID == databaseID else { throw DatabaseFileError.differentDatabase }

        let plaintext: Data
        do {
            let box = try AES.GCM.SealedBox(combined: bytes.dropFirst(PendingEditFormat.headerLength))
            plaintext = try AES.GCM.open(box, using: dataKey, authenticating: Data(header))
        } catch {
            throw DatabaseFileError.corrupted
        }
        do {
            return try PayloadCoding.makeDecoder().decode(PendingEdit.self, from: plaintext)
        } catch {
            throw DatabaseFileError.corrupted
        }
    }
}
