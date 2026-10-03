import CryptoKit
import Foundation

/// Failures in building a new file, as opposed to reading one.
enum DatabaseFileCreationError: Error, Equatable {
    /// The iteration count is outside `1...KeyDerivation.maximumIterations`, so the reader
    /// would refuse the file.
    case iterationsOutOfRange
}

/// The round trip every unlock and save goes through (slice C5, decisions D2 and D3).
///
/// A file is the `FileHeader` bytes followed by the `AES.GCM` combined bytes (nonce,
/// ciphertext, tag) of the JSON payload, sealed with the data key. The header bytes are the
/// GCM authenticated data, so changing any header byte makes the payload fail to open.
enum DatabaseFile {
    /// Makes a new file: random data key, random salt, key derived from `password`, data
    /// key wrapped, header built, payload sealed. Returns the file bytes and the data key.
    ///
    /// `iterations` must be in `1...KeyDerivation.maximumIterations`, so a file is never
    /// written that `open` refuses. The 600,000 floor is the caller's job (calibration).
    static func create(
        database: Database,
        password: String,
        iterations: UInt32,
        databaseID: UUID
    ) throws -> (fileData: Data, dataKey: SymmetricKey) {
        guard (1...KeyDerivation.maximumIterations).contains(iterations) else {
            throw DatabaseFileCreationError.iterationsOutOfRange
        }
        let dataKey = SymmetricKey(size: .bits256)
        let salt = try KeyDerivation.randomSalt()
        let keyEncryptionKey = try KeyDerivation.deriveKey(
            password: password, salt: salt, iterations: iterations)
        let wrappedKey = try KeyDerivation.wrap(dataKey, with: keyEncryptionKey)
        let header = FileHeader(
            databaseID: databaseID, iterations: iterations, salt: salt, wrappedKey: wrappedKey)
        let fileData = try seal(database, header: header, dataKey: dataKey)
        return (fileData, dataKey)
    }

    /// Opens a file with the master password. Order of checks: header, wrapped key
    /// (`.wrongPassword`), payload decryption (`.corrupted`), payload decoding
    /// (`.corrupted`). Nothing is returned unless every step succeeded.
    static func open(
        _ data: Data,
        password: String
    ) throws -> (database: Database, header: FileHeader, dataKey: SymmetricKey) {
        let (header, payloadOffset) = try FileHeader.parse(data)

        let keyEncryptionKey = try KeyDerivation.deriveKey(
            password: password, salt: header.salt, iterations: header.iterations)
        let dataKey = try KeyDerivation.unwrap(header.wrappedKey, with: keyEncryptionKey)

        let database = try decryptPayload(
            of: data, payloadOffset: payloadOffset, dataKey: dataKey,
            sealFailure: .corrupted)
        return (database, header, dataKey)
    }

    /// Opens a file with the data key (Touch ID unlock, slice C6). Header errors pass
    /// through. A key that is not 256 bits, or a payload that GCM refuses, is
    /// `.dataKeyRejected`: a wrong key and damaged ciphertext cannot be told apart, so the
    /// caller falls back to the master password, which diagnoses the file. If GCM succeeds
    /// but the JSON does not decode, the key was right and the file is `.corrupted`.
    static func open(
        _ data: Data,
        dataKey: SymmetricKey
    ) throws -> (database: Database, header: FileHeader) {
        let (header, payloadOffset) = try FileHeader.parse(data)
        guard dataKey.bitCount == 256 else { throw DatabaseFileError.dataKeyRejected }
        let database = try decryptPayload(
            of: data, payloadOffset: payloadOffset, dataKey: dataKey,
            sealFailure: .dataKeyRejected)
        return (database, header)
    }

    /// Changes the master password: opens with `old` (its errors pass through, e.g.
    /// `.wrongPassword`), makes a new salt, derives the key for `new`, wraps the same data
    /// key, and seals the payload again under the new header with a fresh nonce (the header
    /// is authenticated, so the old payload would not open under it). The database UUID and
    /// the data key do not change. Nothing is returned unless every step succeeded, and the
    /// input is never modified, so the caller can write the result atomically.
    ///
    /// `iterations` is validated like `create`, before any key derivation.
    static func changePassword(
        _ data: Data,
        old: String,
        new: String,
        iterations: UInt32
    ) throws -> (fileData: Data, header: FileHeader) {
        guard (1...KeyDerivation.maximumIterations).contains(iterations) else {
            throw DatabaseFileCreationError.iterationsOutOfRange
        }
        let opened = try open(data, password: old)

        let salt = try KeyDerivation.randomSalt()
        let keyEncryptionKey = try KeyDerivation.deriveKey(
            password: new, salt: salt, iterations: iterations)
        let wrappedKey = try KeyDerivation.wrap(opened.dataKey, with: keyEncryptionKey)
        let header = FileHeader(
            databaseID: opened.header.databaseID, iterations: iterations, salt: salt,
            wrappedKey: wrappedKey)
        let fileData = try seal(opened.database, header: header, dataKey: opened.dataKey)
        return (fileData, header)
    }

    /// Encrypts `database` under `dataKey` with a fresh random nonce and returns the whole
    /// file: the header bytes, then the sealed payload.
    static func seal(_ database: Database, header: FileHeader, dataKey: SymmetricKey) throws -> Data {
        let headerBytes = header.encoded()
        let box = try AES.GCM.seal(
            database.encodedPayload(), using: dataKey, nonce: AES.GCM.Nonce(),
            authenticating: headerBytes)
        // `combined` is nil only for a nonce that is not 12 bytes; `AES.GCM.Nonce()` is.
        guard let sealedPayload = box.combined else { throw DatabaseFileError.corrupted }
        return headerBytes + sealedPayload
    }

    /// GCM-opens everything after the header, authenticating the header bytes exactly as
    /// they appear in the file, and decodes the result. The one decrypt path for both
    /// unlocks. A GCM failure (including a payload too short to be a sealed box) throws
    /// `sealFailure`, which the caller picks; a decode failure after GCM succeeded is
    /// always `.corrupted`.
    private static func decryptPayload(
        of data: Data,
        payloadOffset: Int,
        dataKey: SymmetricKey,
        sealFailure: DatabaseFileError
    ) throws -> Database {
        // `payloadOffset` counts from `startIndex`, and a slice may not start at zero.
        let payloadStart = data.index(data.startIndex, offsetBy: payloadOffset)
        let headerBytes = Data(data[data.startIndex..<payloadStart])
        let payloadBytes = Data(data[payloadStart..<data.endIndex])

        let plaintext: Data
        do {
            let box = try AES.GCM.SealedBox(combined: payloadBytes)
            plaintext = try AES.GCM.open(box, using: dataKey, authenticating: headerBytes)
        } catch {
            throw sealFailure
        }
        return try Database(payload: plaintext)
    }
}
