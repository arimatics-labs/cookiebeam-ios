import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import CookieBeam

/// Mirrors `HttpConsentApiTest.kt` (Android). Android runs a local HTTP server; here a
/// `URLProtocol` stub answers inside the `URLSession`, which also sees exactly what is sent.
final class HttpConsentApiTests: XCTestCase {
    // android: gvlUsesOnlyMirrorPathAndRevalidatesWithoutCredentials
    func testGvlUsesOnlyMirrorPathAndRevalidatesWithoutCredentials() async throws {
        let path = "/api/v1/mobile/tcf/gvl?bannerId=fixture&env=staging&lang=de"
        Stub.responseHeaders = ["ETag": "\"abc\""]
        let result = try await api().fetchTcfGvl(path: path, etag: "old")
        guard case let .fetched(_, etag) = result else { return XCTFail("Expected fetched") }
        XCTAssertEqual(etag, "\"abc\"")
        XCTAssertEqual(Stub.seen.last?.uri, path)
        XCTAssertEqual(Stub.seen.last?.headers["If-None-Match"], "old")
        XCTAssertNil(Stub.seen.last?.headers["Authorization"])
        Stub.status = 304
        let cached = try await api().fetchTcfGvl(path: path, etag: "old")
        XCTAssertEqual(cached, .notModified)
        for invalid in ["https://outside.invalid/gvl", "/api/v1/consent/log"] {
            do { _ = try await api().fetchTcfGvl(path: invalid, etag: nil); XCTFail("Accepted non-mirror URL") } catch {}
        }
    }

    struct Seen {
        let method: String
        let uri: String
        let headers: [String: String]
        let body: String
    }

    /// Shared state of the stub. Tests in one class run serially.
    final class Stub: URLProtocol {
        static var seen: [Seen] = []
        static var status = 200
        static var responseBody = ""
        static var responseHeaders: [String: String] = [:]
        static var failWith: URLError?

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            let url = request.url!
            var uri = url.path
            if let query = url.query { uri += "?" + query }
            var headers: [String: String] = [:]
            for name in ["Accept-Language", "If-None-Match", "Authorization", "Content-Type", "User-Agent", "Idempotency-Key"] {
                if let value = request.value(forHTTPHeaderField: name) { headers[name] = value }
            }
            Stub.seen.append(Seen(method: request.httpMethod ?? "GET", uri: uri, headers: headers, body: Stub.readBody(request)))

            if let error = Stub.failWith {
                client?.urlProtocol(self, didFailWithError: error)
                return
            }
            let response = HTTPURLResponse(url: url, statusCode: Stub.status, httpVersion: "HTTP/1.1", headerFields: Stub.responseHeaders)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if Stub.status != 304 {
                client?.urlProtocol(self, didLoad: Data(Stub.responseBody.utf8))
            }
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}

        /// URLSession moves `httpBody` into `httpBodyStream` before a protocol sees it.
        static func readBody(_ request: URLRequest) -> String {
            if let body = request.httpBody { return String(decoding: body, as: UTF8.self) }
            guard let stream = request.httpBodyStream else { return "" }
            stream.open()
            defer { stream.close() }
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                if read <= 0 { break }
                data.append(buffer, count: read)
            }
            return String(decoding: data, as: UTF8.self)
        }
    }

    override func setUp() {
        super.setUp()
        Stub.seen = []
        Stub.status = 200
        Stub.responseBody = Fixtures.deJson
        Stub.responseHeaders = ["ETag": "\"abc\""]
        Stub.failWith = nil
    }

    private func api(key: String? = "test-api-key") -> HttpConsentApi {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Stub.self]
        configuration.urlCache = nil
        return HttpConsentApi(baseUrl: "http://127.0.0.1:9/", apiKey: key, session: URLSession(configuration: configuration))
    }

    // android: fetches the config with query, language and ETag
    func testFetchesTheConfigWithQueryLanguageAndETag() async throws {
        let result = try await api().fetchConfig(publicBannerId: "6f1c2b8e-3a4d-4e5f-9a0b-1c2d3e4f5a6b", environment: "staging", language: "de-AT", etag: "\"old\"")
        guard case let .fetched(body, etag) = result else { return XCTFail("expected fetched, got \(result)") }
        XCTAssertEqual(etag, "\"abc\"")
        XCTAssertEqual(try MobileConfig.parse(body), Fixtures.de)
        XCTAssertEqual(Stub.seen.count, 1)
        let request = try XCTUnwrap(Stub.seen.first)
        XCTAssertEqual(request.method, "GET")
        XCTAssertEqual(request.uri, "/api/v1/mobile/config?bannerId=6f1c2b8e-3a4d-4e5f-9a0b-1c2d3e4f5a6b&env=staging&lang=de-AT")
        XCTAssertEqual(request.headers["Accept-Language"], "de-AT")
        XCTAssertEqual(request.headers["If-None-Match"], "\"old\"")
        XCTAssertNil(request.headers["Authorization"], "config fetches never send the API key")
        XCTAssertEqual(request.headers["User-Agent"], "CookieBeam-SDK/\(CookieBeamSdk.version)")
    }

    // android: maps 304 and 404, and throws on other errors
    func testMaps304And404AndThrowsOnOtherErrors() async throws {
        Stub.status = 304
        let notModified = try await api().fetchConfig(publicBannerId: "b", environment: "production", language: nil, etag: "\"abc\"")
        XCTAssertEqual(notModified, .notModified)
        Stub.status = 404
        Stub.responseBody = #"{"error":"Banner not found","code":"not_found"}"#
        let notFound = try await api().fetchConfig(publicBannerId: "b", environment: "production", language: nil, etag: nil)
        XCTAssertEqual(notFound, .notFound)
        Stub.status = 500
        do {
            _ = try await api().fetchConfig(publicBannerId: "b", environment: "production", language: nil, etag: nil)
            XCTFail("HTTP 500 must throw")
        } catch {
            XCTAssertTrue(error is ConsentApiError, "\(error)")
        }
    }

    // android: posts the consent log with bearer key and platform fields
    func testPostsTheConsentLogWithBearerKeyAndPlatformFields() async throws {
        Stub.status = 201
        Stub.responseBody = #"{"data":{"id":"x"},"version":"v1"}"#
        let result = await api().logConsent(ConsentLogRequest(
            bannerId: "123e4567-e89b-42d3-a456-426614174000",
            consentChoices: ["necessary": true, "analytics": false],
            language: "de",
            timestamp: "2023-11-14T22:13:20Z",
            platform: "ios",
            sdkVersion: "0.1.0"
        ))
        guard case .logged(consentLogId: "x", receipt: nil, receiptUnavailableReason: nil) = result else {
            return XCTFail("expected .logged with the stored id, got \(result)")
        }
        let request = try XCTUnwrap(Stub.seen.first)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.uri, "/api/v1/consent/log")
        XCTAssertEqual(request.headers["Authorization"], "Bearer test-api-key")
        XCTAssertEqual(request.headers["Content-Type"], "application/json")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(request.body.utf8)) as? [String: Any])
        XCTAssertEqual(body["platform"] as? String, "ios")
        XCTAssertEqual(body["sdkVersion"] as? String, "0.1.0")
        XCTAssertEqual(body["bannerId"] as? String, "123e4567-e89b-42d3-a456-426614174000")
        XCTAssertEqual((body["consentChoices"] as? [String: Any])?["analytics"] as? Bool, false)
    }

    // android: classifies consent log failures
    func testClassifiesConsentLogFailures() async {
        let request = ConsentLogRequest(bannerId: "b", consentChoices: ["necessary": true], platform: "ios", sdkVersion: "0.1.0")
        Stub.status = 400
        let rejected = await api().logConsent(request)
        guard case let .rejected(status, _) = rejected else { return XCTFail("expected rejected, got \(rejected)") }
        XCTAssertEqual(status, 400)
        Stub.status = 429
        let tooMany = await api().logConsent(request)
        XCTAssertTrue(tooMany.isRetryable)
        Stub.status = 503
        let unavailable = await api().logConsent(request)
        XCTAssertTrue(unavailable.isRetryable)
        let skipped = await api(key: nil).logConsent(request)
        XCTAssertEqual(skipped, .skipped)

        Stub.failWith = URLError(.cannotConnectToHost)
        let offline = await api().logConsent(request)
        XCTAssertTrue(offline.isRetryable, "network failure is retryable")
    }

    // Train #36 worker review: v1 errors are enveloped, `{ data: { error, code, requestId }, version }`
    // (lib/api/errors.ts apiErrorResponse + createVersionedResponse). The reader looked only at a
    // top-level or `error.code`, so the server's real 409 in-progress body was rejected and the
    // queued log dropped. The body below is the exact shape the server sends.
    // android: the server's enveloped idempotency_in_progress body is retryable
    func testTheServersEnvelopedIdempotencyInProgressBodyIsRetryable() async {
        let request = ConsentLogRequest(bannerId: "b", consentChoices: ["necessary": true], platform: "ios", sdkVersion: "0.1.0")
        Stub.status = 409
        Stub.responseHeaders = ["Retry-After": "2"]
        // The shared contract fixture; tests/unit/mobile/mobile-contract-schema.test.ts checks it is the server's body (#5526).
        Stub.responseBody = Fixtures.read("consent-log/error-409-idempotency-in-progress.json")
        let retry = await api().logConsent(request, idempotencyKey: "key-1")
        XCTAssertEqual(retry, .retryable(reason: "HTTP 409 idempotency_in_progress", retryAfterMs: 2_000))
        Stub.responseBody = #"{"data":{"error":"Conflict","code":"conflict","requestId":"req_2"},"version":"v1"}"#
        let conflict = await api().logConsent(request, idempotencyKey: "key-1")
        guard case let .rejected(status, _) = conflict else { return XCTFail("expected rejected, got \(conflict)") }
        XCTAssertEqual(status, 409)
    }

    // The server answers a resend of a record it is still storing (same Idempotency-Key) with
    // 409 idempotency_in_progress and Retry-After. Before the fix it was rejected, so the queue
    // dropped the record.
    // android: 409 idempotency_in_progress is retryable after Retry-After, other 409s are rejected
    func testIdempotencyInProgressIsRetryableAfterRetryAfterOther409sAreRejected() async {
        let request = ConsentLogRequest(bannerId: "b", consentChoices: ["necessary": true], platform: "ios", sdkVersion: "0.1.0")
        Stub.status = 409
        Stub.responseBody = #"{"error":"A request with this Idempotency-Key is still being processed","code":"idempotency_in_progress","requestId":"r"}"#
        Stub.responseHeaders = ["Retry-After": "3"]
        let retry = await api().logConsent(request, idempotencyKey: "key-1")
        XCTAssertEqual(retry, .retryable(reason: "HTTP 409 idempotency_in_progress", retryAfterMs: 3_000))
        XCTAssertEqual(Stub.seen.last?.headers["Idempotency-Key"], "key-1", "the key is sent as a header")
        Stub.responseHeaders = [:]
        let fallback = await api().logConsent(request, idempotencyKey: "key-1")
        XCTAssertEqual(fallback, .retryable(reason: "HTTP 409 idempotency_in_progress", retryAfterMs: 1_000), "default without the header")
        Stub.responseBody = #"{"error":"Conflict","code":"conflict","requestId":"r"}"#
        let conflict = await api().logConsent(request, idempotencyKey: "key-1")
        guard case let .rejected(status, _) = conflict else { return XCTFail("expected rejected, got \(conflict)") }
        XCTAssertEqual(status, 409)
        Stub.status = 429
        Stub.responseHeaders = ["Retry-After": "999999"]
        let capped = await api().logConsent(request)
        XCTAssertEqual(capped, .retryable(reason: "HTTP 429", retryAfterMs: 300_000), "capped at five minutes")
        XCTAssertNil(Stub.seen.last?.headers["Idempotency-Key"], "an unkeyed send carries no key")
    }

    // ios-only: query values are percent-encoded
    func testQueryValuesArePercentEncoded() {
        XCTAssertEqual(HttpConsentApi.encode("a b&c=d/é"), "a%20b%26c%3Dd%2F%C3%A9")
        XCTAssertEqual(HttpConsentApi.encode("de-AT_x.y~z"), "de-AT_x.y~z")
    }
}
