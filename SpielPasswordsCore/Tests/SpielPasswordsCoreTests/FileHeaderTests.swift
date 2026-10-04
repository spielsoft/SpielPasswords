import Foundation
import Testing
@testable import SpielPasswordsCore

private let fakeID = UUID(uuidString: "00112233-4455-6677-8899-AABBCCDDEEFF")!
private let fakeSalt = Data((0..<16).map { UInt8($0 + 0x10) })
private let fakeWrappedKey = Data((0..<40).map { UInt8($0 + 0x40) })

private func makeHeader(
    version: UInt16 = 1,
    kdfID: UInt8 = 1,
    iterations: UInt32 = 600_000,
    salt: Data = fakeSalt,
    wrappedKey: Data = fakeWrappedKey
) -> FileHeader {
    FileHeader(
        formatVersion: version, databaseID: fakeID, kdfID: kdfID,
        iterations: iterations, salt: salt, wrappedKey: wrappedKey)
}

/// Total size of a valid version-1 header: 4 + 2 + 16 + 1 + 4 + (1 + 16) + (1 + 40).
private let validHeaderLength = 85

private func validBytes() -> Data { makeHeader().encoded() }

/// Overwrite bytes at `offset` in a copy of a valid header.
private func patched(_ offset: Int, _ replacement: [UInt8]) -> Data {
    var data = validBytes()
    data.replaceSubrange(offset..<(offset + replacement.count), with: replacement)
    return data
}

private func parseError(_ data: Data) -> DatabaseFileError? {
    do {
        _ = try FileHeader.parse(data)
        return nil
    } catch let error as DatabaseFileError {
        return error
    } catch {
        return nil
    }
}

@Suite struct FileHeaderTests {
    // MARK: Layout and round trip

    @Test func encodesTheExactBigEndianLayout() {
        var expected = Data("SPWD".utf8)
        expected += [0x00, 0x01]
        expected += [0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77,
                     0x88, 0x99, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF]
        expected += [0x01]
        expected += [0x00, 0x09, 0x27, 0xC0]  // 600_000
        expected += [16] + fakeSalt
        expected += [40] + fakeWrappedKey
        #expect(validBytes() == expected)
        #expect(validBytes().count == validHeaderLength)
    }

    @Test func roundTripKeepsEveryField() throws {
        let header = makeHeader(iterations: 123_456)
        let parsed = try FileHeader.parse(header.encoded())
        #expect(parsed.header == header)
        #expect(parsed.header.formatVersion == 1)
        #expect(parsed.header.databaseID == fakeID)
        #expect(parsed.header.kdfID == 1)
        #expect(parsed.header.iterations == 123_456)
        #expect(parsed.header.salt == fakeSalt)
        #expect(parsed.header.wrappedKey == fakeWrappedKey)
    }

    @Test func reEncodingAParsedHeaderGivesTheOriginalBytes() throws {
        // Encryption uses the header bytes as GCM additional authenticated data.
        let original = validBytes()
        let parsed = try FileHeader.parse(original)
        #expect(parsed.header.encoded() == original)
    }

    @Test func iterationBoundsAreAccepted() throws {
        #expect(try FileHeader.parse(makeHeader(iterations: 1).encoded()).header.iterations == 1)
        let top = KeyDerivation.maximumIterations
        #expect(try FileHeader.parse(makeHeader(iterations: top).encoded()).header.iterations == top)
    }

    // MARK: Payload offset

    @Test func payloadOffsetIsJustPastTheHeader() throws {
        #expect(try FileHeader.parse(validBytes()).payloadOffset == validHeaderLength)
    }

    @Test func payloadOffsetWhenPayloadFollows() throws {
        let payload = Data([0xDE, 0xAD, 0xBE, 0xEF, 0x00])
        let file = validBytes() + payload
        let parsed = try FileHeader.parse(file)
        #expect(parsed.payloadOffset == validHeaderLength)
        #expect(file[parsed.payloadOffset...] == payload)
        #expect(parsed.header.encoded() == file[..<parsed.payloadOffset])
    }

    // MARK: Data slices

    @Test func parsesASliceWithNonZeroStartIndex() throws {
        let payload = Data([1, 2, 3])
        let backing = Data([0xFF, 0xFF, 0xFF]) + validBytes() + payload
        let slice = backing.dropFirst(3)
        #expect(slice.startIndex == 3)
        let parsed = try FileHeader.parse(slice)
        #expect(parsed.header == makeHeader())
        // The offset counts from the slice's first byte.
        #expect(parsed.payloadOffset == validHeaderLength)
        #expect(slice[(slice.startIndex + parsed.payloadOffset)...] == payload)
    }

    @Test func parsedFieldsDoNotDependOnTheSourceStartIndex() throws {
        let backing = Data([0xFF, 0xFF]) + validBytes()
        let parsed = try FileHeader.parse(backing.dropFirst(2))
        #expect(parsed.header.salt.startIndex == 0)
        #expect(parsed.header.wrappedKey.startIndex == 0)
        #expect(parsed.header.encoded() == validBytes())
    }

    @Test func truncatedSliceWithNonZeroStartIndexThrowsInsteadOfCrashing() {
        let backing = Data([0xFF, 0xFF]) + validBytes()
        let slice = backing.dropFirst(2).dropLast(5)
        #expect(parseError(slice) == .corrupted)
    }

    // MARK: Magic

    @Test func emptyDataIsNotADatabase() {
        #expect(parseError(Data()) == .notADatabase)
    }

    @Test func dataShorterThanTheMagicIsNotADatabase() {
        #expect(parseError(Data("SPW".utf8)) == .notADatabase)
        #expect(parseError(Data([0x53])) == .notADatabase)
    }

    @Test func wrongMagicIsNotADatabase() {
        #expect(parseError(patched(0, Array("XPWD".utf8))) == .notADatabase)
        #expect(parseError(patched(3, [0x45])) == .notADatabase)
        #expect(parseError(Data("%PDF-1.7 not a database at all, just some foreign file".utf8)) == .notADatabase)
    }

    @Test func magicIsCheckedBeforeVersion() {
        var data = patched(0, Array("XPWD".utf8))
        data.replaceSubrange(4..<6, with: [0x00, 0x02])
        #expect(parseError(data) == .notADatabase)
    }

    // MARK: Version

    @Test func version2IsUnsupported() {
        #expect(parseError(patched(4, [0x00, 0x02])) == .unsupportedVersion(2))
    }

    @Test func version0AndMaxAreUnsupported() {
        #expect(parseError(patched(4, [0x00, 0x00])) == .unsupportedVersion(0))
        #expect(parseError(patched(4, [0xFF, 0xFF])) == .unsupportedVersion(65_535))
    }

    @Test func versionIsCheckedBeforeKDF() {
        var data = patched(4, [0x00, 0x02])
        data[22] = 9
        #expect(parseError(data) == .unsupportedVersion(2))
    }

    @Test func versionIsCheckedBeforeStructure() {
        // Version 2 files may be laid out differently; do not call them corrupt.
        let data = Data("SPWD".utf8) + [0x00, 0x02]
        #expect(parseError(data) == .unsupportedVersion(2))
    }

    // MARK: KDF

    @Test func kdfID9IsUnsupported() {
        #expect(parseError(patched(22, [9])) == .unsupportedKDF(9))
    }

    @Test func kdfID0IsUnsupported() {
        #expect(parseError(patched(22, [0])) == .unsupportedKDF(0))
    }

    @Test func kdfIsCheckedBeforeTheRestOfTheLayout() {
        // An unknown KDF may carry parameters of any shape, so nothing after the id is judged.
        var data = Data("SPWD".utf8) + [0x00, 0x01] + Data(repeating: 0, count: 16) + [9]
        #expect(parseError(data) == .unsupportedKDF(9))
        data += [0x00, 0x00, 0x00, 0x00, 0xFF]
        #expect(parseError(data) == .unsupportedKDF(9))
    }

    // MARK: Strict KDF 1 fields

    @Test func iterationsZeroIsCorrupted() {
        #expect(parseError(makeHeader(iterations: 0).encoded()) == .corrupted)
    }

    @Test func iterationsAboveTheMaximumAreCorrupted() {
        let over = KeyDerivation.maximumIterations + 1
        #expect(parseError(makeHeader(iterations: over).encoded()) == .corrupted)
        #expect(parseError(makeHeader(iterations: UInt32.max).encoded()) == .corrupted)
    }

    @Test func wrongSaltLengthIsCorrupted() {
        for length in [0, 1, 15, 17, 32, 255] {
            let data = makeHeader(salt: Data(repeating: 0x11, count: length)).encoded()
            #expect(parseError(data) == .corrupted, "salt length \(length)")
        }
    }

    @Test func wrongWrappedKeyLengthIsCorrupted() {
        for length in [0, 1, 39, 41, 48, 255] {
            let data = makeHeader(wrappedKey: Data(repeating: 0x22, count: length)).encoded()
            #expect(parseError(data) == .corrupted, "wrapped key length \(length)")
        }
    }

    @Test func lowIterationCountsAreStillReadable() throws {
        // The 600,000 floor applies when creating, not when reading (DESIGN.md → Encryption).
        let parsed = try FileHeader.parse(makeHeader(iterations: 1_000).encoded())
        #expect(parsed.header.iterations == 1_000)
    }

    // MARK: Truncation

    @Test func everyTruncationOfAValidHeaderThrowsAndNeverCrashes() {
        let full = validBytes()
        for length in 0..<full.count {
            let error = parseError(full.prefix(length))
            #expect(error == .notADatabase || error == .corrupted, "prefix length \(length)")
            if length < 4 {
                #expect(error == .notADatabase, "prefix length \(length)")
            } else {
                #expect(error == .corrupted, "prefix length \(length)")
            }
        }
        #expect(parseError(full) == nil)
    }

    @Test func everyTruncationOfASliceThrowsAndNeverCrashes() {
        let backing = Data([0xAA, 0xBB, 0xCC]) + validBytes()
        for length in 0..<validHeaderLength {
            let slice = backing[3..<(3 + length)]
            let error = parseError(slice)
            #expect(error == .notADatabase || error == .corrupted, "prefix length \(length)")
        }
    }
}
