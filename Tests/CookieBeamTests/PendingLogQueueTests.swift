import XCTest
@testable import CookieBeam

/// Mirrors `PendingLogQueueTest.kt` (Android): unsent consent logs are queued (bounded) with a
/// stable idempotency key, not overwritten (#2991).
final class PendingLogQueueTests: XCTestCase {
    private final class KeyedApi: ConsentApi, @unchecked Sendable {
        var sent: [(key: String?, request: ConsentLogRequest)] = []
        var result: ConsentLogResult = .retryable(reason: "HTTP 503")
        func fetchConfig(publicBannerId: String, environment: String, language: String?, etag: String?) async throws -> ConfigFetchResult {
            .fetched(body: Fixtures.deJson, etag: nil)
        }
        func logConsent(_ request: ConsentLogRequest) async -> ConsentLogResult { sent.append((nil, request)); return result }
        func logConsent(_ request: ConsentLogRequest, idempotencyKey: String) async -> ConsentLogResult {
            sent.append((idempotencyKey, request)); return result
        }
    }
    private final class Clock: @unchecked Sendable { var now: Int64 = 1_700_000_000_000 }

    private static let bannerId = "6f1c2b8e-3a4d-4e5f-9a0b-1c2d3e4f5a6b"
    private let storage = InMemoryConsentStorage()
    private let api = KeyedApi()
    private let clock = Clock()

    private func sdk() -> CookieBeamConsent {
        let clock = self.clock
        return CookieBeamConsent(options: CookieBeamOptions(publicBannerId: Self.bannerId), storage: storage, api: api, clock: { clock.now })
    }
    private func pending() -> String? { storage.snapshot().first { $0.key.hasSuffix("pending-log") }?.value }

    // android: twoUnsentDecisionsAreBothKeptAndSentInOrderWithStableKeys
    func testTwoUnsentDecisionsAreBothKeptAndSentInOrderWithStableKeys() async throws {
        let consent = sdk()
        _ = try await consent.refresh()
        _ = try await consent.acceptAll()
        clock.now += 1000
        _ = try await consent.rejectAll()
        // Before the fix the second decision overwrote the first in a single slot.
        XCTAssertTrue(pending()?.contains("accept_all") == true, "the first unsent decision is kept")
        XCTAssertTrue(pending()?.contains("accept_necessary") == true)
        let firstKey = try XCTUnwrap(api.sent.first?.key, "every attempt carries an idempotency key")
        XCTAssertTrue(api.sent.allSatisfy { $0.key == firstKey }, "the head is retried with the same key, later ones wait")

        api.sent.removeAll()
        api.result = .logged()
        let flushed = await consent.flushPendingLog()
        XCTAssertEqual(flushed, .logged())
        XCTAssertEqual(api.sent.map(\.request.method), ["accept_all", "accept_necessary"])
        XCTAssertEqual(api.sent[0].key, firstKey)
        XCTAssertNotEqual(api.sent[0].key, api.sent[1].key)
        XCTAssertNil(pending(), "the slot is removed once the queue drains")
        let empty = await consent.flushPendingLog()
        XCTAssertNil(empty)
    }

    // android: theQueueIsBoundedAndKeepsTheNewestDecisions
    func testTheQueueIsBoundedAndKeepsTheNewestDecisions() async throws {
        let consent = sdk()
        _ = try await consent.refresh()
        for index in 0..<25 {
            clock.now += 1000
            if index % 2 == 0 { _ = try await consent.acceptAll() } else { _ = try await consent.rejectAll() }
        }
        api.sent.removeAll(); api.result = .logged()
        await consent.flushPendingLog()
        XCTAssertEqual(api.sent.count, 20)
        XCTAssertEqual(Set(api.sent.map(\.key)).count, 20)
        XCTAssertEqual(api.sent.last?.request.method, "accept_all", "the newest (25th, accept) decision is kept")
    }

    // android: aSingleRequestLeftByAnEarlierReleaseIsStillSent
    func testASingleRequestLeftByAnEarlierReleaseIsStillSent() async throws {
        let legacy = ConsentLogRequest(bannerId: "banner", consentChoices: ["necessary": true], platform: "ios", sdkVersion: "1", method: "accept_necessary")
        storage.put("cookiebeam.\(Self.bannerId).production.pending-log", String(decoding: legacy.encoded(), as: UTF8.self))
        let consent = sdk()
        let first = await consent.flushPendingLog()
        let second = await consent.flushPendingLog()
        XCTAssertTrue(first?.isRetryable == true); XCTAssertTrue(second?.isRetryable == true)
        XCTAssertEqual(api.sent.count, 2)
        XCTAssertNotNil(api.sent[0].key)
        XCTAssertEqual(api.sent[0].key, api.sent[1].key, "a legacy entry keeps one key across retries")
        api.result = .logged()
        await consent.flushPendingLog()
        XCTAssertEqual(api.sent.last?.request, legacy)
        XCTAssertNil(pending())
    }

    // android: a409InProgressIsKeptAndResentWithTheSameKeyOnlyAfterRetryAfter
    func testA409InProgressIsKeptAndResentWithTheSameKeyOnlyAfterRetryAfter() async throws {
        let consent = sdk()
        final class Scheduled: @unchecked Sendable { var delays: [Int64] = [] }
        let scheduled = Scheduled()
        consent.onLogRetryAfter = { scheduled.delays.append($0) }
        _ = try await consent.refresh()
        api.result = .retryable(reason: "HTTP 409 idempotency_in_progress", retryAfterMs: 3_000)
        _ = try await consent.acceptAll()
        XCTAssertEqual(api.sent.count, 1)
        let key = api.sent[0].key
        XCTAssertEqual(scheduled.delays, [3_000], "a flush is scheduled after Retry-After")
        XCTAssertNotNil(pending(), "not dropped")

        clock.now += 1_000
        let early = await consent.flushPendingLog()
        XCTAssertTrue(early?.isRetryable == true)
        XCTAssertEqual(api.sent.count, 1, "nothing is resent before Retry-After")

        clock.now += 2_000
        api.result = .logged()
        let resent = await consent.flushPendingLog()
        XCTAssertEqual(resent, .logged())
        XCTAssertEqual(api.sent.count, 2)
        XCTAssertEqual(api.sent.last?.key, key, "the resend reuses the idempotency key")
        XCTAssertNil(pending())
    }

    // ios-only: Android's durable write throws out of flushPendingLog instead
    func testAFailedDequeueWriteStopsTheFlushInsteadOfResendingTheHead() async throws {
        let durable = DurableTestStorage()
        let clock = self.clock
        let consent = CookieBeamConsent(
            options: CookieBeamOptions(publicBannerId: Self.bannerId), storage: durable, api: api, clock: { clock.now })
        _ = try await consent.refresh()
        _ = try await consent.acceptAll()
        clock.now += 1000
        _ = try await consent.rejectAll()
        api.sent.removeAll()

        durable.fail = true
        api.result = .logged()
        let stuck = await consent.flushPendingLog()
        XCTAssertEqual(stuck, .logged())
        XCTAssertEqual(api.sent.count, 1, "the head is sent once, not again in a loop")
        let headKey = api.sent[0].key

        durable.fail = false
        api.sent.removeAll()
        let drained = await consent.flushPendingLog()
        XCTAssertEqual(drained, .logged())
        XCTAssertEqual(api.sent.map(\.request.method), ["accept_all", "accept_necessary"])
        XCTAssertEqual(api.sent[0].key, headKey, "the kept head is resent with its idempotency key")
        XCTAssertNil(durable.snapshot().first { $0.key.hasSuffix("pending-log") })
    }
}
