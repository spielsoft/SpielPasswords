import Foundation
import LocalAuthentication

/// What the device unlocks a database with, for the words and symbol the interface uses
/// (`TouchIDKeyStore` does the unlocking). The Mac says Touch ID. On iOS the wording follows
/// the device: Face ID, Touch ID, or Optic ID when biometry is usable, and the passcode when
/// it is not (no sensor, nothing enrolled, or no permission to use it), which the system
/// accepts in place of biometry for the item (`TouchIDKeyStore`).
nonisolated enum DeviceUnlock {
    enum Kind: Equatable {
        case touchID, faceID, opticID, passcode
    }

    /// The current kind. On iOS it asks the system each time, because enrolling or removing
    /// a face or fingerprint changes it; the question shows no prompt.
    static var kind: Kind {
        #if os(macOS)
        .touchID
        #else
        let context = LAContext()
        var error: NSError?
        let usable = context.canEvaluatePolicy(
            .deviceOwnerAuthenticationWithBiometrics, error: &error)
        // A locked-out sensor is still the device's biometry, which the passcode stands in
        // for until it is back.
        let lockedOut = (error as? LAError)?.code == .biometryLockout
        guard usable || lockedOut else { return .passcode }
        switch context.biometryType {
        case .faceID: return .faceID
        case .touchID: return .touchID
        case .opticID: return .opticID
        default: return .passcode
        }
        #endif
    }

    /// "Face ID", "Touch ID", "Optic ID", or "Passcode".
    static var name: String {
        switch kind {
        case .touchID: "Touch ID"
        case .faceID: "Face ID"
        case .opticID: "Optic ID"
        case .passcode: "Passcode"
        }
    }

    /// The name where a sentence starts with it: "Face ID could not be used", "Your passcode
    /// could not be used".
    static var subject: String {
        kind == .passcode ? "Your passcode" : name
    }

    /// The SF Symbol of the kind.
    static var symbol: String {
        switch kind {
        case .touchID: "touchid"
        case .faceID: "faceid"
        case .opticID: "opticid"
        case .passcode: "key.fill"
        }
    }

    /// "with Face ID", "with your passcode".
    static var withPhrase: String {
        kind == .passcode ? "with your passcode" : "with \(name)"
    }

    /// The unlock screen's button: "Unlock with Face ID", "Unlock with Passcode".
    static var unlockTitle: String { "Unlock with \(name)" }

    /// The menu item that turns the setting on and off: "Use Face ID", "Use Passcode".
    static var useTitle: String { "Use \(name)" }

    /// The question of the offer made after a master-password unlock. It is about the next
    /// unlock, since this one is done: "Use Face ID to unlock “Work” next time?", "Unlock
    /// “Work” with your passcode next time?".
    static func offerQuestion(fileName: String) -> String {
        kind == .passcode
            ? "Unlock “\(fileName)” with your passcode next time?"
            : "Use \(name) to unlock “\(fileName)” next time?"
    }

    /// The offer's accept button.
    static let offerAcceptTitle = "Turn On"

    /// The help text of the offer's accept button.
    static var offerHelp: String { "Unlock this database \(withPhrase) from now on" }
}
