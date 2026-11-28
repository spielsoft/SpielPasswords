import CryptoKit
import Foundation
import LocalAuthentication
import Security
#if os(macOS)
import LocalAuthenticationEmbeddedUI
#endif

/// Keeps a database's data key in the data-protection Keychain, so Touch ID can unlock the
/// database without the master password (`DESIGN.md` → Unlock and lock). One item per
/// database, found by the database UUID.
///
/// The item is a generic password with these attributes:
/// - class `kSecClassGenericPassword`, service "SpielPasswords database key", account the
///   database UUID string, in the data-protection Keychain (`kSecUseDataProtectionKeychain`),
///   not synchronizable (`kSecAttrSynchronizable` false);
/// - access control `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` with `.biometryCurrentSet`
///   on the Mac, so it only ever leaves the Keychain through a Touch ID prompt, never leaves
///   this Mac, and is invalidated when a fingerprint is enrolled or removed; with
///   `.userPresence` on iOS, so it leaves through the device's biometrics or its passcode,
///   as Apple Wallet's does, and a device without Face ID or Touch ID unlocks with its
///   passcode. The iOS item does not depend on the enrolled set, so changing a face or
///   fingerprint leaves it in place.
///
/// The names in this file say Touch ID; on iOS they stand for device unlock, whose words
/// follow the device (`DeviceUnlock`).
///
/// The key bytes are never logged. The temporary copies made here are zeroed once used.
nonisolated enum TouchIDKeyStore {
    static let service = "SpielPasswords database key"

    enum Failure: Error, Equatable {
        /// There is no item for this database (never stored, deleted, or invalidated by a
        /// change to the enrolled fingerprints).
        case notFound
        /// The user cancelled the Touch ID prompt, or it was refused.
        case cancelled
        /// The item held something that is not a 32-byte key.
        case malformed
        /// Any other Keychain failure, with its status.
        case keychain(OSStatus)
    }

    // MARK: Availability

    /// Whether this build can use the data-protection Keychain. Without a Keychain access
    /// group, the Keychain refuses the item (`errSecMissingEntitlement`), so Touch ID is not
    /// offered.
    ///
    /// On the Mac the answer is read from the running process's own signature: the
    /// entitlement is there exactly when `Config/Shared.xcconfig` chose the Touch ID
    /// entitlements file for a build with a signing team. (A bad signature stops the app
    /// from launching at all, so the entitlement being present means the group is usable.)
    /// Unsigned builds (no signature) and ad hoc signed ones read as not entitled.
    ///
    /// iOS has no `SecTask` API, so it asks the Keychain itself: a query for an item that
    /// never exists, which finds nothing when the app may use the Keychain and fails with
    /// `errSecMissingEntitlement` when it may not (a simulator build with no team). It reads
    /// and writes nothing and shows no prompt.
    static let isEntitled: Bool = {
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil),
            let value = SecTaskCopyValueForEntitlement(
                task, "keychain-access-groups" as CFString, nil)
        else { return false }
        return (value as? [String])?.isEmpty == false
        #else
        let probe: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "entitlement probe",
            kSecUseDataProtectionKeychain as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        return SecItemCopyMatching(probe as CFDictionary, nil) != errSecMissingEntitlement
        #endif
    }()

    /// Whether device unlock can be used right now: entitled, and on the Mac a sensor with at
    /// least one fingerprint enrolled. On iOS the system's device-owner check is enough,
    /// which a passcode alone satisfies; with no passcode set it is false.
    static var isAvailable: Bool {
        #if os(macOS)
        isEntitled && isBiometryAvailable
        #else
        isEntitled && isDeviceOwnerAuthenticationAvailable
        #endif
    }

    #if os(macOS)
    /// A sensor with at least one fingerprint enrolled (the system's answer, no prompt).
    static var isBiometryAvailable: Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(
            .deviceOwnerAuthenticationWithBiometrics, error: &error)
    }
    #else
    /// Biometrics or a passcode can authenticate the user (the system's answer, no prompt):
    /// false only when the device has no passcode.
    private static var isDeviceOwnerAuthenticationAvailable: Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    }
    #endif

    // MARK: Item

    private static func baseQuery(databaseID: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: databaseID.uuidString,
            kSecUseDataProtectionKeychain as String: true,
            kSecAttrSynchronizable as String: false,
        ]
    }

    /// The access control every item is stored with. `authenticate(reason:)` evaluates the
    /// same one, so that what it authenticates is what the items ask for.
    fileprivate static func accessControl() throws(Failure) -> SecAccessControl {
        #if os(macOS)
        let flags: SecAccessControlCreateFlags = .biometryCurrentSet
        #else
        let flags: SecAccessControlCreateFlags = .userPresence
        #endif
        var error: Unmanaged<CFError>?
        guard
            let access = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, flags, &error)
        else {
            error?.release()
            throw .keychain(errSecParam)
        }
        return access
    }

    /// Stores `key` for the database, replacing any item already there. Needs no prompt.
    static func save(_ key: SymmetricKey, databaseID: UUID) throws(Failure) {
        guard isEntitled else { throw .keychain(errSecMissingEntitlement) }
        let access = try accessControl()
        var bytes = key.withUnsafeBytes { Data($0) }
        defer { bytes.resetBytes(in: 0..<bytes.count) }

        // Replaced, not updated: updating a protected item can ask for Touch ID.
        SecItemDelete(baseQuery(databaseID: databaseID) as CFDictionary)
        var attributes = baseQuery(databaseID: databaseID)
        attributes[kSecAttrAccessControl as String] = access
        attributes[kSecValueData as String] = bytes
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw .keychain(status) }
    }

    /// Asks for Touch ID (on iOS, Face ID, Touch ID, or the passcode), once, with `reason` in the prompt, and returns the authentication
    /// to read keys with (`TouchIDAuthentication.loadKey`). The prompt is the one that
    /// `LAContext.evaluateAccessControl` shows, for the access control the items are stored
    /// with; Apple documents that after it succeeds the context can be used with keychain
    /// operations so they do not ask the user to authenticate again. That is what lets one
    /// touch open the keys of several databases. Suspends until the prompt is answered.
    /// Throws `.cancelled` when the user cancels or fails the prompt.
    ///
    /// On iOS the access control is `.userPresence`, so the system offers the passcode itself
    /// when biometry is locked out, fails, or is not there; a locked-out sensor is therefore
    /// not a cancel there, and a prompt that ends in an error other than a cancel is a
    /// failure that says so (`.keychain`), such as a passcode that was removed meanwhile
    /// (`LAError.passcodeNotSet`).
    static func authenticate(
        reason: String, using prepared: TouchIDAuthentication? = nil
    ) async throws(Failure) -> TouchIDAuthentication {
        let authentication: TouchIDAuthentication
        if let prepared {
            authentication = prepared
        } else {
            authentication = await TouchIDAuthentication()
        }
        do {
            try await authentication.evaluate(reason: reason)
        } catch {
            switch (error as? LAError)?.code {
            #if os(macOS)
            case .userCancel, .userFallback, .systemCancel, .appCancel, .authenticationFailed,
                .biometryLockout:
                throw .cancelled
            #else
            case .userCancel, .userFallback, .systemCancel, .appCancel, .authenticationFailed:
                throw .cancelled
            #endif
            default:
                throw .keychain(errSecAuthFailed)
            }
        }
        return authentication
    }

    /// Reads the key with a context that `authenticate(reason:)` evaluated, so no prompt is
    /// expected. The caller forbids authentication interaction, so missing authorization
    /// fails with "interaction not allowed" instead of showing another prompt. This is a
    /// small synchronous Keychain operation, performed by the context's owner. Throws
    /// `.notFound` when there is no item (including one invalidated by a change to the
    /// fingerprints) and `.cancelled` when the user cancels a prompt.
    fileprivate static func load(
        databaseID: UUID, context: LAContext
    ) throws(Failure) -> SymmetricKey {
        var query = baseQuery(databaseID: databaseID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecUseAuthenticationContext as String] = context
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard var bytes = result as? Data else { throw .malformed }
            defer { bytes.resetBytes(in: 0..<bytes.count) }
            guard bytes.count == 32 else { throw .malformed }
            return SymmetricKey(data: bytes)
        case errSecItemNotFound:
            throw .notFound
        case errSecUserCanceled, errSecAuthFailed:
            throw .cancelled
        default:
            throw .keychain(status)
        }
    }

    /// Removes the item. Not finding one is fine. Needs no prompt.
    static func delete(databaseID: UUID) {
        SecItemDelete(baseQuery(databaseID: databaseID) as CFDictionary)
    }

    /// Whether an item is stored, without asking for Touch ID: the query forbids any
    /// authentication UI, and "interaction not allowed" means the item is there but is
    /// protected. Always false when not entitled.
    static func exists(databaseID: UUID) -> Bool {
        guard isEntitled else { return false }
        let context = LAContext()
        context.interactionNotAllowed = true
        var query = baseQuery(databaseID: databaseID)
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecUseAuthenticationContext as String] = context
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        return status == errSecSuccess || status == errSecInteractionNotAllowed
    }
}

/// One Touch ID authentication that has happened (`TouchIDKeyStore.authenticate(reason:)`),
/// which can read the keys of several databases without another touch. Made for one unlock
/// of the app's databases and ended with `invalidate()` as soon as the last key is read, so
/// it never outlives that moment.
///
/// LAContext and its embedded AppKit view stay on the main actor. The authenticated
/// Keychain lookup is a small synchronous IPC operation there and explicitly forbids UI;
/// file reads, decryption and merging still run off the main actor. This keeps context
/// ownership checked by Swift rather than sharing a non-Sendable context across actors.
@MainActor
final class TouchIDAuthentication {
    private let context = LAContext()

    #if os(macOS)
    /// Pair Apple's inline view with this exact context before evaluating access control.
    /// The view presents system-owned biometric UI; it never receives the database key.
    func makeEmbeddedView() -> LAAuthenticationView {
        LAAuthenticationView(context: context, controlSize: .large)
    }
    #endif

    /// Starting the evaluation does not block the main thread; LocalAuthentication sends
    /// the answer asynchronously, while invalidate() remains available for cancellation.
    fileprivate func evaluate(reason: String) async throws {
        let access = try TouchIDKeyStore.accessControl()
        context.localizedReason = reason
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            context.evaluateAccessControl(access, operation: .useItem, localizedReason: reason) { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: error ?? LAError(.authenticationFailed))
                }
            }
        }
    }

    /// Authentication has already happened. A key read can never show another prompt;
    /// unavailable authorization fails closed instead. No context leaves this actor.
    func loadKey(databaseID: UUID) throws(TouchIDKeyStore.Failure) -> SymmetricKey {
        context.interactionNotAllowed = true
        return try TouchIDKeyStore.load(databaseID: databaseID, context: context)
    }

    /// Ends the authentication: the context can no longer read anything.
    func invalidate() {
        context.invalidate()
    }
}

/// The databases whose Touch ID offer the user declined ("Not Now"), so it is not made at
/// every unlock. Database UUIDs in `UserDefaults`; no secret.
nonisolated enum TouchIDDeclined {
    private static let key = "touchIDDeclinedDatabases"

    static func contains(_ databaseID: UUID) -> Bool {
        ids.contains(databaseID.uuidString)
    }

    static func insert(_ databaseID: UUID) {
        UserDefaults.standard.set(
            Array(ids.union([databaseID.uuidString])).sorted(), forKey: key)
    }

    static func remove(_ databaseID: UUID) {
        UserDefaults.standard.set(
            Array(ids.subtracting([databaseID.uuidString])).sorted(), forKey: key)
    }

    private static var ids: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }
}
