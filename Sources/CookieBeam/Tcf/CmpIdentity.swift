import Foundation
// Internal identity only; app-facing options never expose an override.
enum CmpIdentity {
    static let COOKIEBEAM_CMP_ID: Int? = 526
    static let COOKIEBEAM_CMP_VERSION = 1
    static let VALIDATION_CMP_ID = 4094
    // IAB Europe lists CMP 526 for "Native App (Mobile)" since 2026-12-17 (#4561, spec 044 T157, #6316), so
    // every banner resolves 526, the same ID as the web CMP; TCF still runs only in apps that turn it on.
    // 4094 is reachable only with an explicit nil production ID (tests). The packaged Apple engine bundles
    // lib/cookiebeam-tcf/src/in-app/native-cmp-identity.ts, which must hold these same values; change
    // them together (tests/unit/tcf/apple-engine-validation-identity.test.ts checks the pair).
    static let VALIDATION_BANNER_IDS: Set<String> = ["2a7ccf5b-eecd-457d-b09e-684195483e6b"]
    // IAB lists 526 for "Native App (Mobile)" only, not "Native App (CTV)" (#4659). Until it does, TCF stays
    // dormant on Apple TV for every banner, validation banner included: the bundled engine's TC string guard
    // accepts only the production ID once one is set, so 4094 can't be encoded (Android TV keeps 4094 for its
    // validation banner, CmpIdentity.kt). Flip together with CmpIdentity.kt and native-cmp-identity.ts.
    static let CTV_REGISTERED = false
    #if os(tvOS)
    static let isTelevision = true
    #else
    static let isTelevision = false
    #endif
    static func resolve(_ banner: String, _ slug: String, _ isProduction: Bool,
                        _ productionId: Int? = COOKIEBEAM_CMP_ID,
                        _ validationBanners: Set<String> = VALIDATION_BANNER_IDS,
                        tv: Bool = isTelevision) -> Int? {
        if tv && !CTV_REGISTERED { return nil }
        if let id = productionId { return (2...4093).contains(id) ? id : nil }
        return slug.range(of: "\\A[a-z0-9]+(?:-[a-z0-9]+)*\\z", options: .regularExpression) != nil && validationBanners.contains(banner)
            ? VALIDATION_CMP_ID : nil
    }
}
