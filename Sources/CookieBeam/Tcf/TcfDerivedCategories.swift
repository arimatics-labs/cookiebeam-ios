enum TcfDerivedCategories {
    // constants.ts DEFAULT_PURPOSE_MAPPING_FLAT. This mapping never drives Accept all.
    static let defaults: [String: Set<Int>] = ["necessary": [], "analytics": [1,7,8,9,10], "marketing": [2,3,4,5,6], "preferences": [11]]
    static func granted(_ purposeConsents: Set<Int>, mapping: [String: Set<Int>] = defaults) -> Set<String> {
        Set(["necessary"]).union(mapping.filter { !$0.value.isEmpty && $0.value.isSubset(of: purposeConsents) }.keys)
    }
}
