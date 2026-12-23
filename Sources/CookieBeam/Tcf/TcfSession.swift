import Foundation
public struct TcfOptions: Equatable, Sendable {
    public let enabled: Bool
    public let privacyChoicesLocation: String?
    /// Unmodified JSON envelope produced by scripts/sdk/tcf-snapshot.mjs.
    public let bundledSnapshot: String?
    public init(enabled: Bool = false, privacyChoicesLocation: String? = nil, bundledSnapshot: String? = nil) {
        self.enabled = enabled; self.privacyChoicesLocation = privacyChoicesLocation; self.bundledSnapshot = bundledSnapshot
    }
}
public struct TcData: Equatable, Sendable {
    public let tcString: String?
    public let gdprApplies: Bool?
    public let purposeConsents: Set<Int>
    public let purposeLegitimateInterests: Set<Int>
    public let vendorConsents: Set<Int>
    public let vendorLegitimateInterests: Set<Int>
    public let specialFeatureOptins: Set<Int>
    public let disclosedVendors: Set<Int>
}
final class TcfSession {
    private static let leaseLock = NSLock()
    private static var enabled = false
    let options: TcfOptions
    private(set) var status: TcfStatus = .dormant
    private(set) var data: TcData?
    private var claimed = false
    init(_ options: TcfOptions) throws {
        self.options = options
        if options.enabled {
            Self.leaseLock.lock(); defer { Self.leaseLock.unlock() }
            if Self.enabled { throw CookieBeamConsentError.tcfAlreadyEnabled }
            Self.enabled = true; claimed = true
        }
    }
    func close() {
        Self.leaseLock.lock(); defer { Self.leaseLock.unlock() }
        if claimed { Self.enabled = false; claimed = false }
    }
    func update(_ status: TcfStatus, data: TcData?) { self.status = status; self.data = data }
    deinit { close() }
}
