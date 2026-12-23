#if canImport(JavaScriptCore)
import Foundation
import CoreFoundation
import JavaScriptCore
import XCTest
@testable import CookieBeam

/// Real JSC test-identity encoder, shared corpus, and the actual platform writer.
/// The test bundle never enters the SDK Resources directory.
enum TcfFixture {
    static let now: Int64 = 1609459200000
    static var root: URL {
        var path = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: path.appendingPathComponent("sdks/contract/fixtures/tcf").path) {
            precondition(path.path != "/", "Repository fixture root not found")
            path.deleteLastPathComponent()
        }
        return path
    }
    static func read(_ name: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent("sdks/contract/fixtures/" + name), encoding: .utf8)
    }
    /// Whether a shared fixture exists (a GVL snapshot can be pending, #2293).
    static func exists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent("sdks/contract/fixtures/" + name).path)
    }
    static func json(_ name: String) throws -> Any { try JSONSerialization.jsonObject(with: Data(read(name).utf8)) }
    static func config(_ name: String = "validation-staging") throws -> TcfConfig {
        try XCTUnwrap(TcfConfig.parse(read("tcf/configs/" + name + ".json")))
    }
    static func gvl(_ name: String = "synthetic-v100") throws -> Gvl { try Gvl.parse(read("tcf/gvl/" + name + ".json")) }
    final class Codec: TcfCodec {
        let context: JSContext
        init() throws {
            context = try XCTUnwrap(JSContext())
            let file = ProcessInfo.processInfo.environment["CB_TCF_TEST_ENGINE_PATH"]
                .map { URL(fileURLWithPath: $0) } ?? root.appendingPathComponent(".tmp/tcf/apple-engine-test.js")
            context.evaluateScript(try String(contentsOf: file, encoding: .utf8))
            XCTAssertNil(context.exception, "Build the separate test engine before running Apple tests")
        }
        func call(_ name: String, _ input: Any) throws -> [String: Any] {
            context.exception = nil
            let value = context.objectForKeyedSubscript("CookieBeamTcfEngine")?.invokeMethod(name, withArguments: [input])
            guard context.exception == nil, let result = value?.toDictionary() as? [String: Any] else { throw CocoaError(.coderReadCorrupt) }
            return result
        }
        func encode(_ input: TcfEncodingInput) throws -> TcfDecoded {
            let result = try call("encode", ["gvl": input.gvl.raw, "now": input.now, "language": input.language,
                "publisherCountryCode": input.config.publisherCountryCode, "consentScreen": input.screen, "platformKind": "phone",
                "choices": JSONSerialization.jsonObject(with: JSONEncoder().encode(input.choices)),
                "publisherRestrictions": input.config.restrictions.map { ["vendorId": $0.vendorId, "purposeId": $0.purposeId, "restrictionType": $0.type] }])
            return try decode(XCTUnwrap(result["tcString"] as? String))
        }
        func decode(_ tc: String) throws -> TcfDecoded {
            let result = try call("decode", tc)
            return try .init(tcString: tc, cmpId: XCTUnwrap(result["cmpId"] as? Int),
                dayMs: XCTUnwrap((result["dayMs"] as? NSNumber)?.int64Value), policy: XCTUnwrap(result["tcfPolicyVersion"] as? Int),
                choices: JSONDecoder().decode(TcfChoices.self, from: JSONSerialization.data(withJSONObject: result)))
        }
        func keys(_ decoded: TcfDecoded, config: TcfConfig, gvl: Gvl, tv: Bool, ac: String?) throws -> [String: TcfValue] {
            var input: [String: Any] = ["tcString": decoded.tcString, "platformKind": tv ? "tv" : "phone",
                "purposeCount": (gvl.raw["purposes"] as? [String: Any] ?? [:]).count,
                "specialFeatureCount": (gvl.raw["specialFeatures"] as? [String: Any] ?? [:]).count]
            if let ac { input["addtlConsent"] = ac }
            return try XCTUnwrap(call("restore", input)["set"] as? [String: Any]).mapValues { value in
                if let text = value as? String { return .text(text) }
                guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), let integer = Int(number.stringValue) else { throw CocoaError(.coderReadCorrupt) }
                return .integer(integer)
            }
        }
    }
}

class TcfPlatformTest: XCTestCase {
    private static let standardLock = DispatchSemaphore(value: 1)
    var saved: [String: Any] = [:]
    var journal: String?
    var unreadable = false
    var failJournal = false
    var store: UserDefaultsInAppKeyStore!
    var codec: TcfFixture.Codec!
    var lifecycle: TcfLifecycle!
    override func setUpWithError() throws {
        Self.standardLock.wait()
        let defaults = UserDefaults.standard
        saved = defaults.dictionaryRepresentation().filter { $0.key.hasPrefix("IABTCF_") }
        for key in saved.keys { defaults.removeObject(forKey: key) }
        store = UserDefaultsInAppKeyStore(defaults: defaults,
            readJournal: { [unowned self] in self.unreadable ? .unreadable : self.journal.map { .readable($0) } ?? .absent },
            writeJournal: { [unowned self] value in if self.failJournal { throw CocoaError(.fileWriteUnknown) }; self.journal = value })
        codec = try TcfFixture.Codec()
        lifecycle = TcfLifecycle(store, codec: codec, identity: { 4095 })
    }
    override func tearDownWithError() throws {
        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("IABTCF_") { defaults.removeObject(forKey: key) }
        for (key, value) in saved { defaults.set(value, forKey: key) }
        lifecycle = nil; store = nil; codec = nil
        Self.standardLock.signal()
    }
    @discardableResult func launch(now: Int64 = TcfFixture.now) throws -> TcfDecision {
        lifecycle.refresh(try TcfFixture.config(), try TcfFixture.gvl(), now: now, fetchedAt: now, latest: 100)
    }
    @discardableResult func act(_ action: TcfAction, now: Int64 = TcfFixture.now, screen: Int = 1) throws -> TcfRecord {
        try lifecycle.act(action, now: now, screen: screen, language: "en")
    }
    func publicValues() throws -> [String: TcfValue] {
        let values = try store.readPublic()
        XCTAssertFalse(values.values.contains { $0 == nil }, "An unreadable owned value survived")
        return values.compactMapValues { $0 }
    }
}
#endif
