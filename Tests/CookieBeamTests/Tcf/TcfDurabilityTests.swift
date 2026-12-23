import Foundation
import XCTest
@testable import CookieBeam

// Test double for contract exercise; does not claim to persist across processes.
final class DurableTestStorage: ConsentStorage {
    private let memory = InMemoryConsentStorage()
    var fail = false
    var durableWrites = 0
    var supportsDurableWrites = true
    func get(_ key: String) -> String? { memory.get(key) }
    func put(_ key: String, _ value: String) { memory.put(key, value) }
    func remove(_ key: String) { memory.remove(key) }
    func putDurably(_ key: String, _ value: String) throws {
        durableWrites += 1
        guard !fail else { throw ConsentStorageDurabilityError.writeFailed }
        memory.put(key, value)
    }
    func snapshot() -> [String: String] { memory.snapshot() }
}
final class TcfDurabilityTests: XCTestCase {
    // android: legacyAndMemoryStoresCannotClaimDurability
    func testLegacyAndMemoryStoresCannotClaimDurability() {
        let memory = InMemoryConsentStorage()
        XCTAssertFalse(memory.supportsDurableWrites)
        XCTAssertThrowsError(try memory.putDurably("journal", "decision")) {
            guard case ConsentStorageDurabilityError.unsupported = $0 else { return XCTFail("wrong error: \($0)") }
        }
        XCTAssertTrue(memory.snapshot().isEmpty)
    }
    // android: durableJournalBarrierPrecedesPublicWritesAndPropagatesFailure
    func testDurableJournalBarrierPrecedesPublicWritesAndPropagatesFailure() throws {
        let store = TcfLifecycleTests.Store()
        store.failPrivateAt = 1
        let lifecycle = TcfLifecycle(store, codec: TcfLifecycleTests.Codec(), identity: { 4095 })
        let decision = lifecycle.refresh(
            TcfConfig.parse(Fixtures.read("tcf/configs/validation-staging.json")),
            try Gvl.parse(Fixtures.read("tcf/gvl/synthetic-v100.json")),
            now: 1609459200000, fetchedAt: 1609459200000, latest: 100)
        XCTAssertEqual(decision.status, .notReady)
        XCTAssertTrue(store.keys.isEmpty)
        XCTAssertEqual(store.writes, 0)
        XCTAssertNil(store.privateValue)
    }
    // ios-only: default Apple durable store
    func testDefaultUserDefaultsStorePersistsAcrossInstances() throws {
        let suite = "cookiebeam.durable-test.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = UserDefaultsConsentStorage(defaults: defaults)
        XCTAssertTrue(store.supportsDurableWrites)
        try store.putDurably("journal", "decision")
        let reopened = UserDefaultsConsentStorage(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertEqual(reopened.get("journal"), "decision")
    }
}
