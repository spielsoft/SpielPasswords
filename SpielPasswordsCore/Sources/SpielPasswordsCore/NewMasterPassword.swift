/// The rule for a master password being chosen (New Database, and later Change Master
/// Password): it must be typed twice, the same both times. `DESIGN.md` sets no length or
/// strength rule, so there is none.
public enum NewMasterPassword {
    public enum Problem: Error, Equatable, Sendable {
        /// Nothing was entered.
        case empty
        /// The confirmation differs from the password.
        case mismatch
    }

    /// The first problem with the pair, or nil when the password may be used. An empty
    /// password is reported before a mismatch. Strings compare by canonical equivalence,
    /// the same equivalence the key derivation normalizes to (DESIGN.md → Encryption).
    public static func validate(_ password: String, confirmation: String) -> Problem? {
        if password.isEmpty { return .empty }
        if password != confirmation { return .mismatch }
        return nil
    }
}
