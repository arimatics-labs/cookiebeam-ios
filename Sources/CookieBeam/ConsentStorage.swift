import Foundation
#if canImport(Security)
import Security
#endif

/// Key-value persistence for the SDK. Values are opaque strings (JSON).
///
/// Implementations must be safe to call from any thread. The SDK ships three:
/// ``KeychainConsentStorage`` (default), ``UserDefaultsConsentStorage`` and
/// ``InMemoryConsentStorage`` (tests and previews).
public protocol ConsentStorage: AnyObject {
    func get(_ key: String) -> String?
    func put(_ key: String, _ value: String)
    func remove(_ key: String)
    /// Opt in only if putDurably waits for persistence and throws on any failure.
    var supportsDurableWrites: Bool { get }
    func putDurably(_ key: String, _ value: String) throws
}
public enum ConsentStorageDurabilityError: Error, CustomStringConvertible {
    case unsupported
    case writeFailed
    case keychainWriteFailed(Int32)
    public var description: String {
        switch self {
        case .unsupported: return "TCF requires synchronous durable ConsentStorage writes; implement supportsDurableWrites and putDurably"
        case .writeFailed: return "TCF durable storage write failed"
        case let .keychainWriteFailed(status): return "TCF durable Keychain write failed (\(status))"
        }
    }
}
public extension ConsentStorage {
    var supportsDurableWrites: Bool { false }
    func putDurably(_ key: String, _ value: String) throws { throw ConsentStorageDurabilityError.unsupported }
}

/// Non-persistent storage for tests, previews and headless use.
public final class InMemoryConsentStorage: ConsentStorage, @unchecked Sendable {
    private var values: [String: String] = [:]
    private let lock = NSLock()

    public init() {}

    public func get(_ key: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return values[key]
    }

    public func put(_ key: String, _ value: String) {
        lock.lock(); defer { lock.unlock() }
        values[key] = value
    }

    public func remove(_ key: String) {
        lock.lock(); defer { lock.unlock() }
        values.removeValue(forKey: key)
    }

    /// Snapshot of everything stored, for tests.
    public func snapshot() -> [String: String] {
        lock.lock(); defer { lock.unlock() }
        return values
    }
}

/// Storage in `UserDefaults`.
///
/// The stored data is not secret (consent choices and the public banner config), and
/// `UserDefaults` is removed when the app is deleted, so a reinstall asks again. Use a
/// dedicated suite to keep the SDK's keys apart from the app's own defaults.
public final class UserDefaultsConsentStorage: ConsentStorage, @unchecked Sendable {
    private let defaults: UserDefaults

    /// - Parameter suiteName: a `UserDefaults` suite (for example an App Group to share consent
    ///   with an extension); nil uses `UserDefaults.standard`.
    public init(suiteName: String? = "com.cookiebeam.consent") {
        if let suiteName = suiteName, let suite = UserDefaults(suiteName: suiteName) {
            defaults = suite
        } else {
            defaults = .standard
        }
    }

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    public func get(_ key: String) -> String? { defaults.string(forKey: key) }

    public func put(_ key: String, _ value: String) { defaults.set(value, forKey: key) }

    public var supportsDurableWrites: Bool { true }
    public func putDurably(_ key: String, _ value: String) throws {
        defaults.set(value, forKey: key)
        // A TCF journal/audit barrier is stricter than ordinary category writes.
        guard defaults.synchronize() else { throw ConsentStorageDurabilityError.writeFailed }
    }

    public func remove(_ key: String) { defaults.removeObject(forKey: key) }
}

#if canImport(Security)
/// Storage in the Keychain as generic-password items (`kSecClassGenericPassword`), one item per key.
///
/// The default accessibility is `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`: readable by
/// background work after the first unlock, never synced to iCloud or restored to another device.
///
/// Keychain items survive deleting the app on iOS. A reinstall therefore keeps the earlier
/// decision (still subject to revision, region and expiry checks). If your privacy notice promises
/// otherwise, call ``CookieBeamConsent/reset()`` on first launch or use ``UserDefaultsConsentStorage``.
public final class KeychainConsentStorage: ConsentStorage, @unchecked Sendable {
    private let service: String
    private let accessGroup: String?
    private let accessibility: CFString

    /// - Parameters:
    ///   - service: `kSecAttrService` of the items.
    ///   - accessGroup: a Keychain access group to share consent with your app extensions.
    ///   - accessibility: a `kSecAttrAccessible…` constant.
    public init(
        service: String = "com.cookiebeam.consent",
        accessGroup: String? = nil,
        accessibility: CFString = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    ) {
        self.service = service
        self.accessGroup = accessGroup
        self.accessibility = accessibility
    }

    private func baseQuery(_ key: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        if let accessGroup = accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        return query
    }

    public func get(_ key: String) -> String? {
        var query = baseQuery(key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func put(_ key: String, _ value: String) { try? putDurably(key, value) }
    public var supportsDurableWrites: Bool { true }
    public func putDurably(_ key: String, _ value: String) throws {
        let query = baseQuery(key)
        let update: [String: Any] = [kSecValueData as String: Data(value.utf8), kSecAttrAccessible as String: accessibility]
        var status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(update) { _, new in new } as CFDictionary, nil)
            if status == errSecDuplicateItem { status = SecItemUpdate(query as CFDictionary, update as CFDictionary) }
        }
        guard status == errSecSuccess else { throw ConsentStorageDurabilityError.keychainWriteFailed(status) }
    }

    public func remove(_ key: String) {
        _ = SecItemDelete(baseQuery(key) as CFDictionary)
    }
}
#endif

/// Storage keys, namespaced per banner and environment so one app can host several banners.
/// Same layout as the Android SDK: `cookiebeam.<publicBannerId>.<env>.<name>`.
struct StorageKeys {
    let tcfJournal: String
    let state: String
    let config: String
    let configEtag: String
    let pendingLog: String
    let receipt: String

    init(publicBannerId: String, environment: String) {
        let prefix = "cookiebeam.\(publicBannerId).\(environment)."
        tcfJournal = prefix + "tcf-journal"
        state = prefix + "state"
        config = prefix + "config"
        configEtag = prefix + "config.etag"
        pendingLog = prefix + "pending-log"
        receipt = prefix + "receipt"
    }
}
