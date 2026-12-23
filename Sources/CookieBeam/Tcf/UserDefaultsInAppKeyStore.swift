#if canImport(Security)
import Foundation
import CoreFoundation
import Security

/// Phone/tablet and Apple TV adapter. Lifecycle owns the journal, generation and migration decision.
/// No public initializer permits another defaults suite or a shared access group.
///
/// `tv` must match the lifecycle's `tv`: on Apple TV the plan also carries `IABGPP_2_TCString`,
/// which this adapter writes, removes and reads back alongside the IABTCF_* keys. A phone adapter
/// re-validating a TV plan rejected that key and wrote nothing (hosted run 41743412627).
package final class UserDefaultsInAppKeyStore: TcfPersistence {
    enum Failure: Error { case privateUnavailable, keychain(OSStatus), invalidPlan }
    private let defaults: UserDefaults
    private let readJournal: () -> TcfPrivateRead
    private let writeJournal: (String) throws -> Void
    private let lock = NSRecursiveLock()
    private let tv: Bool

    package convenience init(publicBannerId: String, environment: String, tv: Bool) {
        let account = "cookiebeam.\(publicBannerId).\(environment).tcf-journal"
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.cookiebeam.consent", kSecAttrAccount as String: account]
        self.init(defaults: .standard, tv: tv, readJournal: {
            var read = query
            read[kSecReturnData as String] = true; read[kSecMatchLimit as String] = kSecMatchLimitOne
            var value: CFTypeRef?
            let status = SecItemCopyMatching(read as CFDictionary, &value)
            if status == errSecItemNotFound { return .absent }
            guard status == errSecSuccess, let data = value as? Data,
                  let text = String(data: data, encoding: .utf8) else { return .unreadable }
            return .readable(text)
        }, writeJournal: { value in
            let update: [String: Any] = [kSecValueData as String: Data(value.utf8),
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
            var status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
            if status == errSecItemNotFound {
                status = SecItemAdd(query.merging(update) { _, new in new } as CFDictionary, nil)
                if status == errSecDuplicateItem { status = SecItemUpdate(query as CFDictionary, update as CFDictionary) }
            }
            guard status == errSecSuccess else { throw Failure.keychain(status) }
        })
    }

    // Internal seam for platform tests. Never exposed to SDK consumers.
    init(defaults: UserDefaults, tv: Bool = false, readJournal: @escaping () -> TcfPrivateRead,
         writeJournal: @escaping (String) throws -> Void) {
        self.defaults = defaults; self.tv = tv; self.readJournal = readJournal; self.writeJournal = writeJournal
    }
    private func owned(_ key: String) -> Bool { key.hasPrefix("IABTCF_") || (tv && key == "IABGPP_2_TCString") }
    package func readPrivate() -> TcfPrivateRead { locked { readJournal() } }
    package func writePrivate(_ value: String) throws { try locked { try writeJournal(value) } }
    package func readPublic() throws -> [String: TcfValue?] {
        try locked {
            var values: [String: TcfValue?] = [:]
            for (key, value) in defaults.dictionaryRepresentation() where owned(key) {
                if let string = value as? String { values[key] = .text(string) }
                else if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), let integer = Int(number.stringValue) {
                    values[key] = .integer(integer)
                } else {
                    // A Bool, array, Double or other type the IAB table never uses: keep the name
                    // with no value so lifecycle removes it through the journaled plan, as Android
                    // does. Never coerce it, and never remove it here, before the private journal.
                    values[key] = .some(nil)
                }
            }
            return values
        }
    }
    package func commitPublic(_ plan: KeyWritePlan) throws {
        try locked {
            guard case .readable = readJournal() else { throw Failure.privateUnavailable }
            guard plan.remove.allSatisfy(owned) else { throw Failure.invalidPlan }
            var next: [String: TcfValue] = [:]
            for (key, value) in plan.set {
                guard next.updateValue(value, forKey: key) == nil else { throw Failure.invalidPlan }
            }
            let validated = try KeyWritePlan.make([], next, tv: tv)
            // Finish all stale removals before the replacement values. Removing a
            // stale TC key follows other removals so observers see no stale consent.
            for key in plan.remove.sorted(by: { a, b in
                if a == "IABTCF_TCString" { return false }
                if b == "IABTCF_TCString" { return true }
                return a < b
            }) { defaults.removeObject(forKey: key) }
            for (key, value) in validated.set {
                switch value { case let .integer(number): defaults.set(number, forKey: key)
                case let .text(text): defaults.set(text, forKey: key) }
            }
            // UserDefaults writes are immediately observable, not a disk transaction.
            // The durable Keychain journal lets lifecycle reconcile after a crash.
        }
    }
    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock(); defer { lock.unlock() }; return try body()
    }
}
#endif
