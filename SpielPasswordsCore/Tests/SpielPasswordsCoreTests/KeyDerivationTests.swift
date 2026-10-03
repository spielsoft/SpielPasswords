import CryptoKit
import Foundation
import Testing
@testable import SpielPasswordsCore

private func bytes(_ key: SymmetricKey) -> Data {
    key.withUnsafeBytes { Data($0) }
}

private func hex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

/// Low count so the suite stays fast. Real files use 600,000 or more.
private let testIterations: UInt32 = 1_000
private let salt = Data(repeating: 0xAB, count: 16)

@Suite struct KeyDerivationTests {
    @Test func matchesRFC7914PBKDF2SHA256Vector() throws {
        // RFC 7914 section 11: P = "passwd", S = "salt", c = 1, first 32 bytes of the output.
        let key = try KeyDerivation.deriveKey(
            password: "passwd", salt: Data("salt".utf8), iterations: 1)
        #expect(hex(bytes(key)) == "55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc")
    }

    @Test func derivedKeyIs32Bytes() throws {
        let key = try KeyDerivation.deriveKey(password: "pw", salt: salt, iterations: testIterations)
        #expect(bytes(key).count == 32)
    }

    @Test func samePasswordAndSaltGiveSameKey() throws {
        let a = try KeyDerivation.deriveKey(password: "pw", salt: salt, iterations: testIterations)
        let b = try KeyDerivation.deriveKey(password: "pw", salt: salt, iterations: testIterations)
        #expect(bytes(a) == bytes(b))
    }

    @Test func differentSaltGivesDifferentKey() throws {
        let other = Data(repeating: 0xCD, count: 16)
        let a = try KeyDerivation.deriveKey(password: "pw", salt: salt, iterations: testIterations)
        let b = try KeyDerivation.deriveKey(password: "pw", salt: other, iterations: testIterations)
        #expect(bytes(a) != bytes(b))
    }

    @Test func differentPasswordGivesDifferentKey() throws {
        let a = try KeyDerivation.deriveKey(password: "pw1", salt: salt, iterations: testIterations)
        let b = try KeyDerivation.deriveKey(password: "pw2", salt: salt, iterations: testIterations)
        #expect(bytes(a) != bytes(b))
    }

    @Test func differentIterationCountGivesDifferentKey() throws {
        let a = try KeyDerivation.deriveKey(password: "pw", salt: salt, iterations: testIterations)
        let b = try KeyDerivation.deriveKey(password: "pw", salt: salt, iterations: testIterations + 1)
        #expect(bytes(a) != bytes(b))
    }

    @Test func nfcAndNFDSpellingsOfCafeGiveSameKey() throws {
        let nfc = "caf\u{00E9}"
        let nfd = "cafe\u{0301}"
        // Guard the test itself: the two spellings must differ at the byte level.
        #expect(Array(nfc.utf8) != Array(nfd.utf8))
        let a = try KeyDerivation.deriveKey(password: nfc, salt: salt, iterations: testIterations)
        let b = try KeyDerivation.deriveKey(password: nfd, salt: salt, iterations: testIterations)
        #expect(bytes(a) == bytes(b))
    }

    @Test func emptyPasswordStillDerivesAKey() throws {
        let key = try KeyDerivation.deriveKey(password: "", salt: salt, iterations: testIterations)
        #expect(bytes(key).count == 32)
    }

    @Test func zeroIterationsThrowsInsteadOfReturningAKey() {
        #expect(throws: KeyDerivationError.self) {
            _ = try KeyDerivation.deriveKey(password: "pw", salt: salt, iterations: 0)
        }
    }

    @Test func randomSaltIs16BytesAndDiffersEachTime() throws {
        let a = try KeyDerivation.randomSalt()
        let b = try KeyDerivation.randomSalt()
        #expect(a.count == 16)
        #expect(b.count == 16)
        #expect(a != b)
    }

    @Test func calibratedIterationsNeverBelowFloor() {
        // Tiny target: the floor must still apply. No timing is asserted.
        #expect(KeyDerivation.calibratedIterations(target: 0.0001) >= 600_000)
        #expect(KeyDerivation.minimumIterations == 600_000)
    }

    @Test func calibratedIterationsNeverAboveCeiling() {
        // Huge target: Apple's calibration returns a count past the ceiling, so the clamp
        // must apply. No timing is asserted.
        let result = KeyDerivation.calibratedIterations(target: 10_000)
        #expect(result <= KeyDerivation.maximumIterations)
        #expect(result >= KeyDerivation.minimumIterations)
        #expect(KeyDerivation.maximumIterations == 50_000_000)
    }

    @Test func calibratedIterationsToleratesUnusableTargets() {
        let targets: [TimeInterval] = [
            .nan, .infinity, -.infinity, -1, -0.5, 0, .greatestFiniteMagnitude,
        ]
        for target in targets {
            let result = KeyDerivation.calibratedIterations(target: target)
            #expect(result >= KeyDerivation.minimumIterations)
            #expect(result <= KeyDerivation.maximumIterations)
        }
    }

    @Test func wrapThenUnwrapReturnsTheDataKey() throws {
        let kek = try KeyDerivation.deriveKey(password: "pw", salt: salt, iterations: testIterations)
        let dataKey = SymmetricKey(size: .bits256)
        let wrapped = try KeyDerivation.wrap(dataKey, with: kek)
        #expect(wrapped.count == 40)
        let unwrapped = try KeyDerivation.unwrap(wrapped, with: kek)
        #expect(bytes(unwrapped) == bytes(dataKey))
    }

    @Test func unwrapWithKeyFromDifferentPasswordThrowsWrongPassword() throws {
        let kek = try KeyDerivation.deriveKey(password: "right", salt: salt, iterations: testIterations)
        let wrongKek = try KeyDerivation.deriveKey(password: "wrong", salt: salt, iterations: testIterations)
        let wrapped = try KeyDerivation.wrap(SymmetricKey(size: .bits256), with: kek)
        #expect(throws: DatabaseFileError.wrongPassword) {
            _ = try KeyDerivation.unwrap(wrapped, with: wrongKek)
        }
    }

    @Test func unwrapOfTamperedWrappedKeyThrowsWrongPassword() throws {
        let kek = try KeyDerivation.deriveKey(password: "pw", salt: salt, iterations: testIterations)
        var wrapped = try KeyDerivation.wrap(SymmetricKey(size: .bits256), with: kek)
        wrapped[wrapped.startIndex] ^= 0x01
        #expect(throws: DatabaseFileError.wrongPassword) {
            _ = try KeyDerivation.unwrap(wrapped, with: kek)
        }
    }

    @Test func unwrapOfMalformedLengthThrowsWrongPassword() throws {
        let kek = try KeyDerivation.deriveKey(password: "pw", salt: salt, iterations: testIterations)
        #expect(throws: DatabaseFileError.wrongPassword) {
            _ = try KeyDerivation.unwrap(Data(repeating: 0, count: 7), with: kek)
        }
        #expect(throws: DatabaseFileError.wrongPassword) {
            _ = try KeyDerivation.unwrap(Data(), with: kek)
        }
    }

    @Test func wrapRejectsADataKeyThatIsNot256Bits() throws {
        let kek = try KeyDerivation.deriveKey(password: "pw", salt: salt, iterations: testIterations)
        #expect(throws: KeyDerivationError.self) {
            _ = try KeyDerivation.wrap(SymmetricKey(size: .bits128), with: kek)
        }
    }

    @Test func unwrapRejectsAWrappedKeyThatIsNot256Bits() throws {
        let kek = try KeyDerivation.deriveKey(password: "pw", salt: salt, iterations: testIterations)
        let short = try AES.KeyWrap.wrap(SymmetricKey(size: .bits128), using: kek)
        #expect(throws: DatabaseFileError.wrongPassword) {
            _ = try KeyDerivation.unwrap(short, with: kek)
        }
    }
}
