import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What the SDK sends to `POST /api/v1/consent/log`.
///
/// Schema: `sdks/contract/consent-log.v1.request.schema.json`. Nil fields are omitted from the JSON.
public struct ConsentLogRequest: Codable, Equatable, Sendable {
    /// Internal banner id (``MobileConfig/banner``.id).
    public let bannerId: String
    public let consentChoices: [String: Bool]
    public let language: String?
    /// ISO 8601 instant of the decision.
    public let timestamp: String?
    public let platform: String
    public let sdkVersion: String
    /// Random per-device id of this banner's consent (``ConsentState/consentId``). Stored as proof
    /// with the record (the web consent cookie id plays the same role) and required for a receipt.
    /// It is not derived from any device identifier.
    public let consentId: String?
    /// `accept_all`, `accept_necessary`, `consent_given` or `consent_changed`.
    public let method: String?
    /// `banner`, `preferences` or `api`.
    public let collectionMethod: String?
    /// Ask for a signed consent receipt in the response.
    public let receipt: Bool?
    /// Receipt audience: an `https://` origin of one of the banner's domains; nil = primary domain.
    public let receiptAudience: String?
    public let tcf: TcfLogPayload?

    public init(
        bannerId: String,
        consentChoices: [String: Bool],
        language: String? = nil,
        timestamp: String? = nil,
        platform: String,
        sdkVersion: String,
        consentId: String? = nil,
        method: String? = nil,
        collectionMethod: String? = nil,
        receipt: Bool? = nil,
        receiptAudience: String? = nil,
        tcf: TcfLogPayload? = nil
    ) {
        self.bannerId = bannerId
        self.consentChoices = consentChoices
        self.language = language
        self.timestamp = timestamp
        self.platform = platform
        self.sdkVersion = sdkVersion
        self.consentId = consentId
        self.method = method
        self.collectionMethod = collectionMethod
        self.receipt = receipt
        self.receiptAudience = receiptAudience
        self.tcf = tcf
    }

    func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)) ?? Data("{}".utf8)
    }
}

/// Persisted with the pending request; retries retain the exact decision.
public struct TcfLogPayload: Codable, Equatable, Sendable {
    public let tcString: String
    public let addtlConsent: String?
    public let environment: String?

    public init(tcString: String, addtlConsent: String? = nil, environment: String? = nil) {
        self.tcString = tcString
        self.addtlConsent = addtlConsent
        self.environment = environment
    }
}

public enum ConfigFetchResult: Equatable, Sendable {
    case fetched(body: String, etag: String?)
    /// The server answered 304 for the supplied ETag.
    case notModified
    /// 404: unknown, inactive or unpublished banner/environment.
    case notFound
}

/// A signed consent receipt returned by the consent log (receipt v6, `cb-consent-receipt+jws`).
///
/// Keep ``token`` as proof of the recorded choice; anyone can verify it with
/// `POST /api/consent/receipt/verify` (`{ token, audience }`) or offline against the keys at
/// ``verificationKeysPath``.
public struct ConsentReceipt: Codable, Equatable, Sendable {
    /// Compact JWS.
    public let token: String
    public let consentLogId: String
    /// The `aud` claim: the banner domain origin the receipt is bound to.
    public let audience: String
    /// When the server recorded the consent (ISO 8601).
    public let recordedAt: String
    public let verificationKeysPath: String

    public static let defaultVerificationKeysPath = "/.well-known/cookiebeam-jwks.json"

    public init(
        token: String,
        consentLogId: String,
        audience: String,
        recordedAt: String,
        verificationKeysPath: String = ConsentReceipt.defaultVerificationKeysPath
    ) {
        self.token = token
        self.consentLogId = consentLogId
        self.audience = audience
        self.recordedAt = recordedAt
        self.verificationKeysPath = verificationKeysPath
    }
}

public enum ConsentLogResult: Equatable, Sendable {
    /// Stored by CookieBeam. `consentLogId` is the stored record's id when the server returned one;
    /// `receipt` is the signed receipt when one was requested and issued; `receiptUnavailableReason`
    /// says why a requested receipt was not issued (`no_audience`, `signing_unavailable`).
    case logged(consentLogId: String? = nil, receipt: ConsentReceipt? = nil, receiptUnavailableReason: String? = nil)
    /// Accepted but not stored (for example the team's monthly limit); not retried.
    case notStored(reason: String?)
    /// No API key configured: nothing was sent.
    case skipped
    /// Rejected for good (400/401/403/404); retrying the same request cannot succeed.
    case rejected(status: Int, body: String?)
    /// Network error, 429, 5xx, or `409 idempotency_in_progress` (the server is still storing an
    /// earlier send of the same record); worth retrying later. `retryAfterMs` is the server's
    /// `Retry-After` when it sent one: the record is not resent before that delay has passed.
    case retryable(reason: String, retryAfterMs: Int64? = nil)

    var isRetryable: Bool {
        if case .retryable = self { return true }
        return false
    }

    /// Reads a 2xx body of the consent log (`sdks/contract/consent-log.v1.response.schema.json`).
    /// Unparseable bodies still count as ``logged(consentLogId:receipt:receiptUnavailableReason:)``:
    /// the server accepted the record.
    public static func fromSuccessBody(_ body: String?) -> ConsentLogResult {
        guard let body = body,
              let root = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any],
              let data = root["data"] as? [String: Any]
        else { return .logged() }
        if let stored = data["stored"] as? Bool, stored == false {
            return .notStored(reason: data["reason"] as? String)
        }
        let id = data["id"] as? String
        guard let receipt = data["receipt"] as? [String: Any] else { return .logged(consentLogId: id) }
        switch receipt["status"] as? String {
        case "issued":
            let payload = receipt["payload"] as? [String: Any]
            guard let token = receipt["token"] as? String, let audience = payload?["aud"] as? String else {
                return .logged(consentLogId: id, receiptUnavailableReason: "malformed_receipt")
            }
            return .logged(
                consentLogId: id,
                receipt: ConsentReceipt(
                    token: token,
                    consentLogId: payload?["consentLogId"] as? String ?? id ?? "",
                    audience: audience,
                    recordedAt: payload?["recordedAt"] as? String ?? "",
                    verificationKeysPath: receipt["verificationKeys"] as? String ?? ConsentReceipt.defaultVerificationKeysPath
                )
            )
        default:
            return .logged(consentLogId: id, receiptUnavailableReason: receipt["reason"] as? String ?? "unknown")
        }
    }
}

/// A config request failed (network error or an unexpected HTTP status).
public struct ConsentApiError: Error, CustomStringConvertible, Sendable {
    public let message: String
    public var description: String { message }
}

/// Network boundary of the SDK; replace it in tests or to route consent logs through your backend.
public protocol ConsentApi: AnyObject {
    /// Fetches the mobile config.
    ///
    /// - Throws: on network failure or an unexpected status.
    func fetchConfig(publicBannerId: String, environment: String, language: String?, etag: String?) async throws -> ConfigFetchResult

    func fetchTcfGvl(path: String, etag: String?) async throws -> ConfigFetchResult

    /// Posts one consent record. Never throws for HTTP or network errors.
    func logConsent(_ request: ConsentLogRequest) async -> ConsentLogResult

    /// Posts one queued consent record with its stable `idempotencyKey`: a retry of the same record
    /// carries the same key, so the server stores it once. The default ignores the key, so a custom
    /// implementation written before keys existed keeps working.
    func logConsent(_ request: ConsentLogRequest, idempotencyKey: String) async -> ConsentLogResult
}

public extension ConsentApi {
    func logConsent(_ request: ConsentLogRequest, idempotencyKey: String) async -> ConsentLogResult {
        await logConsent(request)
    }

    func fetchTcfGvl(path: String, etag: String?) async throws -> ConfigFetchResult {
        throw ConsentApiError(message: "TCF mirror transport unavailable")
    }
}

/// ``ConsentApi`` over `URLSession` (no extra dependencies).
///
/// A key shipped in an app can be extracted: use a dedicated, revocable key with only the
/// `consent:write` scope, or relay logs through your backend with your own ``ConsentApi``.
public final class HttpConsentApi: ConsentApi, @unchecked Sendable {
    public static let defaultBaseUrl = "https://cookiebeam.com"

    private let baseUrl: String
    private let apiKey: String?
    private let session: URLSession
    private let userAgent: String

    /// - Parameters:
    ///   - baseUrl: CookieBeam app origin, e.g. `https://cookiebeam.com`.
    ///   - apiKey: key with the `consent:write` scope for the consent log, or nil to skip
    ///     logging (config fetches need no key and never send it).
    ///   - timeout: request timeout in seconds.
    ///   - session: a custom session (tests); defaults to an ephemeral session without a URL cache,
    ///     so ETag revalidation is handled by the SDK only.
    ///
    /// `baseUrl` must use `https`; plain `http` is accepted only for loopback test servers
    /// (`localhost`, `127.0.0.1`, `[::1]`), the same rule as the Android client. Any other base URL
    /// is a programming error and stops the app.
    public init(
        baseUrl: String = HttpConsentApi.defaultBaseUrl,
        apiKey: String? = nil,
        timeout: TimeInterval = 10,
        session: URLSession? = nil,
        userAgent: String = "CookieBeam-SDK/\(CookieBeamSdk.version)"
    ) {
        var trimmed = baseUrl
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        precondition(Self.isAllowedBaseUrl(trimmed), "baseUrl must use https (got \(baseUrl))")
        self.baseUrl = trimmed
        self.apiKey = apiKey
        self.userAgent = userAgent
        if let session = session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.urlCache = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.timeoutIntervalForRequest = timeout
            configuration.timeoutIntervalForResource = timeout * 3
            self.session = URLSession(configuration: configuration)
        }
    }

    public func fetchConfig(publicBannerId: String, environment: String, language: String?, etag: String?) async throws -> ConfigFetchResult {
        var query = "bannerId=" + Self.encode(publicBannerId) + "&env=" + Self.encode(environment)
        let lang = language.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        if let lang = lang { query += "&lang=" + Self.encode(lang) }
        var request = try makeRequest(path: "/api/v1/mobile/config?" + query, method: "GET")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let lang = lang { request.setValue(lang, forHTTPHeaderField: "Accept-Language") }
        if let etag = etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }

        let (data, response) = try await send(request)
        let body = String(data: data, encoding: .utf8) ?? ""
        switch response.statusCode {
        case 200:
            return .fetched(body: body, etag: response.value(forHTTPHeaderField: "ETag"))
        case 304:
            return .notModified
        case 404:
            return .notFound
        default:
            throw ConsentApiError(message: "Config request failed with HTTP \(response.statusCode): \(body)")
        }
    }

    public func fetchTcfGvl(path: String, etag: String?) async throws -> ConfigFetchResult {
        guard let relative = URLComponents(string: path), relative.scheme == nil, relative.host == nil, relative.fragment == nil,
              relative.percentEncodedPath == "/api/v1/mobile/tcf/gvl" else { throw ConsentApiError(message: "Expected relative CookieBeam GVL endpoint") }
        var request = try makeRequest(path: path, method: "GET")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        let (data, response) = try await send(request)
        guard data.count <= 16 * 1024 * 1024 else { throw ConsentApiError(message: "GVL response too large") }
        switch response.statusCode {
        case 200: return .fetched(body: String(decoding: data, as: UTF8.self), etag: response.value(forHTTPHeaderField: "ETag"))
        case 304: return .notModified
        case 404: return .notFound
        default: throw ConsentApiError(message: "GVL request failed with HTTP \(response.statusCode)")
        }
    }

    public func logConsent(_ request: ConsentLogRequest) async -> ConsentLogResult {
        await post(request, idempotencyKey: nil)
    }

    public func logConsent(_ request: ConsentLogRequest, idempotencyKey: String) async -> ConsentLogResult {
        await post(request, idempotencyKey: idempotencyKey)
    }

    private func post(_ request: ConsentLogRequest, idempotencyKey: String?) async -> ConsentLogResult {
        guard let key = apiKey else { return .skipped }
        do {
            var urlRequest = try makeRequest(path: "/api/v1/consent/log", method: "POST")
            urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
            urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
            urlRequest.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            if let idempotencyKey { urlRequest.setValue(idempotencyKey, forHTTPHeaderField: "Idempotency-Key") }
            urlRequest.httpBody = request.encoded()
            let (data, response) = try await send(urlRequest)
            let status = response.statusCode
            let body = String(data: data, encoding: .utf8)
            let retryAfter = Self.retryAfterMs(response.value(forHTTPHeaderField: "Retry-After"))
            if (200...299).contains(status) { return .fromSuccessBody(body) }
            if status == 429 || status >= 500 { return .retryable(reason: "HTTP \(status)", retryAfterMs: retryAfter) }
            // Same Idempotency-Key still being stored: keep the record and resend it after
            // Retry-After, never drop it (lib/api/idempotency.ts).
            if status == 409 && Self.isIdempotencyInProgress(body) {
                return .retryable(reason: "HTTP 409 idempotency_in_progress", retryAfterMs: retryAfter ?? Self.defaultRetryAfterMs)
            }
            return .rejected(status: status, body: body)
        } catch {
            return .retryable(reason: String(describing: error))
        }
    }

    private func makeRequest(path: String, method: String) throws -> URLRequest {
        guard let url = URL(string: baseUrl + path) else {
            throw ConsentApiError(message: "Invalid URL: \(baseUrl + path)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request, delegate: NoRedirects.shared)
        guard let http = response as? HTTPURLResponse else {
            throw ConsentApiError(message: "Not an HTTP response")
        }
        return (data, http)
    }

    static let defaultRetryAfterMs: Int64 = 1_000
    static let maxRetryAfterMs: Int64 = 300_000

    /// `Retry-After` in delta-seconds, capped at five minutes; an HTTP date or junk is ignored.
    static func retryAfterMs(_ header: String?) -> Int64? {
        guard let seconds = header.flatMap({ Int64($0.trimmingCharacters(in: .whitespaces)) }), seconds >= 0 else { return nil }
        return seconds > maxRetryAfterMs / 1000 ? maxRetryAfterMs : seconds * 1000
    }

    /// v1 errors are enveloped: `{ "data": { "error", "code", "requestId" }, "version" }`
    /// (lib/api/errors.ts). The bare `{ code }` and `{ error: { code } }` shapes are still read.
    static func isIdempotencyInProgress(_ body: String?) -> Bool {
        guard let body, let root = (try? JSONSerialization.jsonObject(with: Data(body.utf8))) as? [String: Any] else { return false }
        let code = (root["data"] as? [String: Any])?["code"] ?? (root["error"] as? [String: Any])?["code"] ?? root["code"]
        return code as? String == "idempotency_in_progress"
    }

    /// `https`, or plain `http` to a loopback host (tests).
    static func isAllowedBaseUrl(_ url: String) -> Bool {
        guard let components = URLComponents(string: url), let scheme = components.scheme?.lowercased() else { return false }
        if scheme == "https" { return true }
        guard scheme == "http", let host = components.host?.lowercased() else { return false }
        return host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "[::1]"
    }

    /// RFC 3986 unreserved characters stay; everything else is percent-encoded.
    static func encode(_ value: String) -> String {
        var allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}

/// Redirects are not followed (same as the Android client): a 3xx surfaces as an unexpected status.
private final class NoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = NoRedirects()

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
