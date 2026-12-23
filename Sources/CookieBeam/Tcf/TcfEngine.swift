#if canImport(JavaScriptCore)
import Foundation
import JavaScriptCore
import Dispatch
/// System engine only, evaluated from the bundled resource. No remote script API.
final class TcfEngine {
    enum Failure: Error { case missingResource, invalidEngine, evaluationFailed, invalidResult }
    private let queue = DispatchQueue(label: "com.cookiebeam.tcf.engine")
    private let context: JSContext
    init() throws {
        #if SWIFT_PACKAGE
        let resourceBundle = Bundle.module
        #else
        let containingBundle = Bundle(for: TcfEngine.self)
        guard let bundleURL = containingBundle.url(forResource: "CookieBeam_Tcf", withExtension: "bundle"),
              let resourceBundle = Bundle(url: bundleURL) else { throw Failure.missingResource }
        #endif
        guard let url = resourceBundle.url(forResource: "cookiebeam-tcf-engine", withExtension: "js", subdirectory: "TCFResources")
            ?? resourceBundle.url(forResource: "cookiebeam-tcf-engine", withExtension: "js") else { throw Failure.missingResource }
        let source = try String(contentsOf: url, encoding: .utf8)
        guard let context = JSContext() else { throw Failure.invalidEngine }
        self.context = context
        try queue.sync {
            // A plain JSContext exposes no DOM, filesystem or native bridge callbacks.
            context.evaluateScript(source)
            guard context.exception == nil, context.objectForKeyedSubscript("CookieBeamTcfEngine")?.isObject == true else { throw Failure.evaluationFailed }
        }
    }
    func encode(_ input: [String: Any]) throws -> [String: Any] { try call("encode", input) }
    func restore(_ input: [String: Any]) throws -> [String: Any] { try call("restore", input) }
    func decode(_ tcString: String) throws -> [String: Any] { try call("decode", tcString) }
    private func call(_ name: String, _ input: Any) throws -> [String: Any] {
        try queue.sync {
            context.exception = nil
            let result = context.objectForKeyedSubscript("CookieBeamTcfEngine")?.invokeMethod(name, withArguments: [input])
            guard context.exception == nil else { context.exception = nil; throw Failure.evaluationFailed }
            guard let dictionary = result?.toDictionary() as? [String: Any] else { throw Failure.invalidResult }
            return dictionary
        }
    }
}
#endif
