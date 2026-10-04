#if os(macOS)
import CryptoKit
import Foundation
import LocalAuthentication
import Security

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

    /// Stores `key` for the database, replacing any item already there. Needs no prompt.
    static func save(_ key: SymmetricKey, databaseID: UUID) throws(Failure) {
        guard isEntitled else { throw .keychain(errSecMissingEntitlement) }
        var error: Unmanaged<CFError>?
        guard
            let access = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .biometryCurrentSet, &error)
        else {
            error?.release()
            throw .keychain(errSecParam)
        }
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

    /// Reads the key, which asks for Touch ID with `reason` in the prompt. Blocks until the
    /// prompt is answered, so call it off the main actor. Throws `.notFound` when there is
    /// no item (including one invalidated by a change to the fingerprints) and `.cancelled`
    /// when the user cancels the prompt.
    static func load(
        databaseID: UUID, context: LAContext, reason: String
    ) throws(Failure) -> SymmetricKey {
        context.localizedReason = reason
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
