#if os(macOS)
import CryptoKit
import Foundation
import LocalAuthentication
import Security
import Synchronization

/// Keeps a database's data key in the data-protection Keychain, so Touch ID can unlock the
/// database without the master password (`DESIGN.md` → Unlock and lock). One item per
/// database, found by the database UUID.
///
/// The item is a generic password with these attributes:
/// - class `kSecClassGenericPassword`, service "SpielPasswords database key", account the
///   database UUID string, in the data-protection Keychain (`kSecUseDataProtectionKeychain`),
///   not synchronizable (`kSecAttrSynchronizable` false);
/// - access control `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` with `.biometryCurrentSet`,
///   so it only ever leaves the Keychain through a Touch ID prompt, never leaves this Mac,
///   and is invalidated when a fingerprint is enrolled or removed.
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

    /// Whether this build was signed with a Keychain access group. Without one, the
    /// data-protection Keychain refuses the item (`errSecMissingEntitlement`), so Touch ID
    /// is not offered. Read from the running process's own signature: the entitlement is
    /// there exactly when `Config/Shared.xcconfig` chose the Touch ID entitlements file for
    /// a build with a signing team. (A bad signature stops the app from launching at all, so
    /// the entitlement being present means the group is usable.) Unsigned builds (no
    /// signature) and ad hoc signed ones read as not entitled.
    static let isEntitled: Bool = {
        guard let task = SecTaskCreateFromSelf(nil),
            let value = SecTaskCopyValueForEntitlement(
                task, "keychain-access-groups" as CFString, nil)
        else { return false }
        return (value as? [String])?.isEmpty == false
    }()

    /// Whether Touch ID can be used right now: entitled, a sensor, and at least one
    /// fingerprint enrolled.
    static var isAvailable: Bool {
        isEntitled && isBiometryAvailable
    }

    /// A sensor with at least one fingerprint enrolled (the system's answer, no prompt).
    static var isBiometryAvailable: Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(
            .deviceOwnerAuthenticationWithBiometrics, error: &error)
    }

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
    private static func accessControl() throws(Failure) -> SecAccessControl {
        var error: Unmanaged<CFError>?
        guard
            let access = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .biometryCurrentSet, &error)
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

    /// Asks for Touch ID, once, with `reason` in the prompt, and returns the authentication
    /// to read keys with (`TouchIDAuthentication.loadKey`). The prompt is the one that
    /// `LAContext.evaluateAccessControl` shows, for the access control the items are stored
    /// with; Apple documents that after it succeeds the context can be used with keychain
    /// operations so they do not ask the user to authenticate again. That is what lets one
    /// touch open the keys of several databases. Suspends until the prompt is answered.
    /// Throws `.cancelled` when the user cancels or fails the prompt.
    static func authenticate(reason: String) async throws(Failure) -> TouchIDAuthentication {
        let access = try accessControl()
        let context = LAContext()
        do {
            try await context.evaluateAccessControl(
                access, operation: .useItem, localizedReason: reason)
        } catch {
            switch (error as? LAError)?.code {
            case .userCancel, .userFallback, .systemCancel, .appCancel, .authenticationFailed,
                .biometryLockout:
                throw .cancelled
            default:
                throw .keychain(errSecAuthFailed)
            }
        }
        // Only used if a read ever does prompt again, which is not expected.
        context.localizedReason = reason
        return TouchIDAuthentication(context)
    }

    /// Reads the key with a context that `authenticate(reason:)` evaluated, so no prompt is
    /// expected. If the Keychain asks anyway, the context's `localizedReason` is the prompt's
    /// text, and with `interactionNotAllowed` set it fails with "interaction not allowed"
    /// instead. Blocks if a prompt does show, so call it off the main actor. Throws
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
/// `LAContext` is not `Sendable`, and this is read from the background work of different
/// sessions, so the context lives in a `Mutex`: one read at a time, and the context never
/// leaves the lock.
nonisolated final class TouchIDAuthentication: Sendable {
    private let context: Mutex<LAContext>

    fileprivate init(_ authenticated: sending LAContext) {
        context = Mutex(authenticated)
    }

    /// Reads the database's key with this authentication. With `allowingPrompt` false the
    /// read can never show a prompt: if the Keychain would need one, it fails with
    /// `.keychain(errSecInteractionNotAllowed)`. Blocks while the Keychain answers, so call it
    /// off the main actor. Failures are `TouchIDKeyStore.load`'s.
    func loadKey(databaseID: UUID, allowingPrompt: Bool) throws(TouchIDKeyStore.Failure)
        -> SymmetricKey
    {
        try context.withLock { context throws(TouchIDKeyStore.Failure) in
            context.interactionNotAllowed = !allowingPrompt
            return try TouchIDKeyStore.load(databaseID: databaseID, context: context)
        }
    }

    /// Ends the authentication: the context can no longer read anything.
    func invalidate() {
        context.withLock { $0.invalidate() }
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
#endif
