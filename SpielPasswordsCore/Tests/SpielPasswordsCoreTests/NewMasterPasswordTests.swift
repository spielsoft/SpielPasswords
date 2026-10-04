import Testing
@testable import SpielPasswordsCore

@Suite("NewMasterPassword")
struct NewMasterPasswordTests {
    @Test func matchingNonEmptyPasswordsAreAccepted() {
        #expect(NewMasterPassword.validate("fake-password", confirmation: "fake-password") == nil)
    }

    @Test func anEmptyPasswordIsEmptyEvenWhenTheConfirmationMatches() {
        #expect(NewMasterPassword.validate("", confirmation: "") == .empty)
    }

    @Test func anEmptyPasswordIsEmptyBeforeItIsAMismatch() {
        #expect(NewMasterPassword.validate("", confirmation: "something") == .empty)
    }

    @Test func differentConfirmationIsAMismatch() {
        #expect(NewMasterPassword.validate("fake-password", confirmation: "fake-passwore") == .mismatch)
        #expect(NewMasterPassword.validate("fake-password", confirmation: "") == .mismatch)
    }

    @Test func caseAndSurroundingSpacesCount() {
        #expect(NewMasterPassword.validate("Fake", confirmation: "fake") == .mismatch)
        #expect(NewMasterPassword.validate("fake", confirmation: "fake ") == .mismatch)
        // A password of only spaces is not empty: DESIGN.md sets no other rules.
        #expect(NewMasterPassword.validate("   ", confirmation: "   ") == nil)
    }

    @Test func canonicallyEquivalentSpellingsMatch() {
        // "café" typed precomposed and decomposed is the same password (NFC),
        // and Swift's String equality already treats them as equal.
        #expect(NewMasterPassword.validate("caf\u{E9}", confirmation: "cafe\u{301}") == nil)
    }
}
