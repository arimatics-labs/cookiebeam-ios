import Foundation
public enum TcfStatus: String, Codable, Sendable { case dormant = "DORMANT", notApplicable = "NOT_APPLICABLE", notReady = "NOT_READY", awaitingAction = "AWAITING_ACTION", current = "CURRENT" }
struct TcfDecisionInput {
    var cmpId: Int?; var gdprApplies: Bool?; var gvlVersion: Int?; var latestVersion: Int?
    var fetchedAt: Int64?; var now: Int64; var lifetimeDays: Int
    var recordValid: Bool?; var recordCmpId: Int?; var policy: Int?; var recordPolicy: Int?
    var disclosed: Set<Int>; var storedDisclosed: Set<Int>; var savedAt: Int64?; var privateReadable = true
}
struct TcfDecision { var status: TcfStatus; var reason: String? = nil; var mayWrite = true }
enum TcfDecider {
    static func decide(_ i: TcfDecisionInput) -> TcfDecision {
        if !i.privateReadable { return .init(status: .notReady, reason: "private-unreadable", mayWrite: false) }
        if i.cmpId == nil { return .init(status: .dormant) }
        if i.gdprApplies == false { return .init(status: .notApplicable) }
        if i.now < 0 { return .init(status: .notReady, reason: "invalid-clock", mayWrite: false) }
        if !(1...395).contains(i.lifetimeDays) { return .init(status: .notReady, reason: "invalid-lifetime") }
        var discard: String? = nil
        if i.recordValid == false { discard = "corrupt" }
        else if i.recordValid == true {
            if i.recordCmpId != i.cmpId { discard = "cmp-id" }
            else if i.policy != nil && i.recordPolicy != i.policy { discard = "policy-version" }
            else if !i.disclosed.isSubset(of: i.storedDisclosed) { discard = "vendor-scope" }
            else if let saved = i.savedAt {
                if saved < 0 || saved > i.now || i.now - saved >= Int64(i.lifetimeDays) * 86400000 { discard = "expired" }
            } else { discard = "expired" }
        }
        guard i.gdprApplies == true, let version = i.gvlVersion, let latest = i.latestVersion,
              version > 0, latest > 0, version >= latest - 1, let fetched = i.fetchedAt, fetched >= 0, fetched <= i.now, i.now - fetched <= 604800000 else {
            return .init(status: .notReady, reason: discard)
        }
        return .init(status: i.recordValid == true && discard == nil ? .current : .awaitingAction, reason: discard)
    }
}
