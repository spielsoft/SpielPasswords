import CommonCrypto
import CryptoKit
import Foundation
import Security

/// Failures in the key-derivation machinery itself, as opposed to a wrong password.
/// Internal: callers outside the core never see key-derivation details.
enum KeyDerivationError: Error, Equatable {
    /// `CCKeyDerivationPBKDF` returned a non-success status.
    case derivationFailed(status: Int32)
    /// `SecRandomCopyBytes` returned a non-success status.
    case randomGenerationFailed(status: Int32)
    /// The data key handed to `wrap` was not 256 bits.
    case invalidDataKeySize
}

/// Turns the master password into the key that wraps the data key (DESIGN.md → Encryption).
enum KeyDerivation {
    static let derivedKeyLength = 32
    static let saltLength = 16
    /// Password length handed to `CCCalibratePBKDF`; calibration only needs a typical size.
    private static let typicalPasswordLength = 16
    /// Floor for newly created databases (DESIGN.md → Encryption).
    static let minimumIterations: UInt32 = 600_000
    /// Upper bound the file reader accepts (DESIGN.md → Encryption). Calibration never exceeds it, so a file
    /// this app writes is always one it can open.
    static let maximumIterations: UInt32 = 50_000_000

    /// PBKDF2-HMAC-SHA256 over the NFC-normalized UTF-8 bytes of `password`.
    static func deriveKey(password: String, salt: Data, iterations: UInt32) throws -> SymmetricKey {
        let passwordBytes = Array(password.precomposedStringWithCanonicalMapping.utf8)
        let saltBytes = Array(salt)
        var derived = [UInt8](repeating: 0, count: derivedKeyLength)

        let status = passwordBytes.withUnsafeBufferPointer { pw in
            saltBytes.withUnsafeBufferPointer { s in
                derived.withUnsafeMutableBufferPointer { out in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        UnsafeRawPointer(pw.baseAddress)?.assumingMemoryBound(to: CChar.self),
                        pw.count,
                        s.baseAddress,
                        s.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        iterations,
                        out.baseAddress,
                        out.count)
                }
            }
        }
        guard status == kCCSuccess else {
            throw KeyDerivationError.derivationFailed(status: status)
        }
        return SymmetricKey(data: derived)
    }

    /// 16 random bytes for a new database or a password change.
    static func randomSalt() throws -> Data {
        var salt = Data(count: saltLength)
        let status = salt.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, buffer.count, buffer.baseAddress!)
        }
        guard status == errSecSuccess else {
            throw KeyDerivationError.randomGenerationFailed(status: status)
        }
        return salt
    }

    /// Iteration count that makes one derivation take about `target` seconds on this
    /// machine, never below `minimumIterations` and never above `maximumIterations`.
    /// Uses Apple's `CCCalibratePBKDF`. A target that is not a positive finite number
    /// gets the floor.
    static func calibratedIterations(target: TimeInterval = 0.5) -> UInt32 {
        guard target.isFinite, target > 0 else { return minimumIterations }
        let milliseconds = UInt32(min(max((target * 1000).rounded(), 1), Double(UInt32.max)))

        let calibrated = CCCalibratePBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2),
            typicalPasswordLength,
            saltLength,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
            derivedKeyLength,
            milliseconds)
        guard calibrated > 0 else { return minimumIterations }
        return min(max(calibrated, minimumIterations), maximumIterations)
    }

    /// RFC 3394 AES Key Wrap of a 256-bit data key. The result is 40 bytes.
    static func wrap(_ dataKey: SymmetricKey, with keyEncryptionKey: SymmetricKey) throws -> Data {
        guard dataKey.bitCount == 256 else { throw KeyDerivationError.invalidDataKeySize }
        return try AES.KeyWrap.wrap(dataKey, using: keyEncryptionKey)
    }

    /// Reverses `wrap`. Any failure (wrong key, damaged bytes, wrong length, or a result
    /// that is not a 256-bit key) means the password was wrong or the header was altered,
    /// and is reported as `.wrongPassword`.
    static func unwrap(_ wrapped: Data, with keyEncryptionKey: SymmetricKey) throws -> SymmetricKey {
        let key: SymmetricKey
        do {
            key = try AES.KeyWrap.unwrap(wrapped, using: keyEncryptionKey)
        } catch {
            throw DatabaseFileError.wrongPassword
        }
        guard key.bitCount == 256 else { throw DatabaseFileError.wrongPassword }
        return key
    }
}
