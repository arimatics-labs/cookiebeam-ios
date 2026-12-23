import Foundation

/// Known-user consent identity sync contract for iOS (#6208 FR-150).
/// Schemas: `sdks/contract/consent-identity.v1.{request,response}.schema.json`.
public enum ConsentIdentityContract {
    public static let platformHeader = "X-CookieBeam-Platform"
    public static let syncPath = "/api/cdn/consent-identity"
}

public struct IdentitySession: Equatable, Sendable {
    public let grant: String
    public let expiresAt: String
    public let version: Int

    public init(grant: String, expiresAt: String, version: Int) {
        self.grant = grant
        self.expiresAt = expiresAt
        self.version = version
    }
}

public struct IdentityRestrict: Equatable, Sendable {
    public let refusedCategories: [String]
    public let allowedServices: [String: [String]]
    public let usOptOutChoices: [String: Bool]
    public let gpcRespected: Bool
    public let keepAsOwn: Bool

    public init(
        refusedCategories: [String],
        allowedServices: [String: [String]] = [:],
        usOptOutChoices: [String: Bool] = [:],
        gpcRespected: Bool = false,
        keepAsOwn: Bool = false
    ) {
        self.refusedCategories = refusedCategories
        self.allowedServices = allowedServices
        self.usOptOutChoices = usOptOutChoices
        self.gpcRespected = gpcRespected
        self.keepAsOwn = keepAsOwn
    }
}

public struct IdentityKeep: Equatable, Sendable {
    public let usOptOutChoices: [String: Bool]
    public let gpcRespected: Bool

    public init(usOptOutChoices: [String: Bool] = [:], gpcRespected: Bool = false) {
        self.usOptOutChoices = usOptOutChoices
        self.gpcRespected = gpcRespected
    }
}

public struct IdentitySyncAnswer: Equatable, Sendable {
    public let grant: String
    public let expiresAt: String
    public let version: Int
    public let applyCategories: Set<String>?
    public let applyAllowedServices: [String: [String]]
    public let applyGpcRespected: Bool?
    public let applyUsOptOutChoices: [String: Bool]
    public let restrict: IdentityRestrict?
    public let clear: Bool
    public let keep: IdentityKeep?
    public let logRestore: Bool
}

public enum IdentityOutcome: Equatable, Sendable {
    case ok(IdentitySyncAnswer)
    case unauthorized
    case error(status: Int, code: String)
}

public struct IdentityLocalRecord: Equatable, Sendable {
    public var choices: [String: Bool]
    public var fromSubject: Bool
    public var gpcRespected: Bool
    public var usOptOutChoices: [String: Bool]
    public var allowedServices: [String: [String]]

    public init(
        choices: [String: Bool],
        fromSubject: Bool,
        gpcRespected: Bool = false,
        usOptOutChoices: [String: Bool] = [:],
        allowedServices: [String: [String]] = [:]
    ) {
        self.choices = choices
        self.fromSubject = fromSubject
        self.gpcRespected = gpcRespected
        self.usOptOutChoices = usOptOutChoices
        self.allowedServices = allowedServices
    }
}

public enum ConsentIdentityParser {
    public static func parseResponse(status: Int, data: Data) -> IdentityOutcome {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return .error(status: status, code: "invalid_json")
        }
        if status == 401 { return .unauthorized }
        guard (200...299).contains(status) else {
            return .error(status: status, code: (obj["error"] as? String) ?? "request_failed")
        }
        guard
            let grant = obj["grant"] as? String,
            let expiresAt = obj["expiresAt"] as? String,
            let version = obj["version"] as? Int,
            let clear = obj["clear"] as? Bool,
            let logRestore = obj["logRestore"] as? Bool
        else {
            return .error(status: status, code: "malformed_response")
        }

        let applyObj = obj["apply"] as? [String: Any]
        let applyCategories = (applyObj?["categories"] as? [String]).map(Set.init)
        let applyServices = (applyObj?["services"] as? [String: [String]]) ?? [:]
        let applyGpc = applyObj?["gpcRespected"] as? Bool
        let applyOptOuts = (applyObj?["usOptOutChoices"] as? [String: Bool]) ?? [:]

        let restrictObj = obj["restrict"] as? [String: Any]
        let restrict = restrictObj.map {
            IdentityRestrict(
                refusedCategories: ($0["refusedCategories"] as? [String]) ?? [],
                allowedServices: ($0["allowedServices"] as? [String: [String]]) ?? [:],
                usOptOutChoices: ($0["usOptOutChoices"] as? [String: Bool]) ?? [:],
                gpcRespected: ($0["gpcRespected"] as? Bool) ?? false,
                keepAsOwn: ($0["keepAsOwn"] as? Bool) ?? false
            )
        }

        let keepObj = obj["keep"] as? [String: Any]
        let keep = keepObj.map {
            IdentityKeep(
                usOptOutChoices: ($0["usOptOutChoices"] as? [String: Bool]) ?? [:],
                gpcRespected: ($0["gpcRespected"] as? Bool) ?? false
            )
        }

        return .ok(IdentitySyncAnswer(
            grant: grant,
            expiresAt: expiresAt,
            version: version,
            applyCategories: applyCategories,
            applyAllowedServices: applyServices,
            applyGpcRespected: applyGpc,
            applyUsOptOutChoices: applyOptOuts,
            restrict: restrict,
            clear: clear,
            keep: keep,
            logRestore: logRestore
        ))
    }

    public static func applyAnswer(
        current: IdentityLocalRecord?,
        answer: IdentitySyncAnswer,
        knownCategories: [String]
    ) -> IdentityLocalRecord? {
        if let applyCategories = answer.applyCategories {
            var choices: [String: Bool] = [:]
            for id in knownCategories { choices[id] = applyCategories.contains(id) }
            for id in applyCategories { choices[id] = true }
            return IdentityLocalRecord(
                choices: choices,
                fromSubject: true,
                gpcRespected: answer.applyGpcRespected ?? false,
                usOptOutChoices: answer.applyUsOptOutChoices,
                allowedServices: answer.applyAllowedServices
            )
        }
        if let restrict = answer.restrict {
            var choices = current?.choices ?? [:]
            for refused in restrict.refusedCategories { choices[refused] = false }
            var optOuts = current?.usOptOutChoices ?? [:]
            for (k, v) in restrict.usOptOutChoices { optOuts[k] = v }
            var services = current?.allowedServices ?? [:]
            // Only what both lists allow: a restriction never gives back a service this device holds back.
            for (category, allowed) in restrict.allowedServices {
                services[category] = services[category].map { held in held.filter { allowed.contains($0) } } ?? allowed
            }
            return IdentityLocalRecord(
                choices: choices,
                // A synced cache that signing out clears, unless it was added to a choice made on this device.
                fromSubject: !restrict.keepAsOwn && current?.fromSubject != false,
                gpcRespected: (current?.gpcRespected == true) || restrict.gpcRespected,
                usOptOutChoices: optOuts,
                allowedServices: services
            )
        }
        if answer.clear {
            if let keep = answer.keep, keep.gpcRespected || !keep.usOptOutChoices.isEmpty {
                return IdentityLocalRecord(
                    choices: [:],
                    fromSubject: false,
                    gpcRespected: keep.gpcRespected,
                    usOptOutChoices: keep.usOptOutChoices
                )
            }
            return nil
        }
        return current
    }
}
