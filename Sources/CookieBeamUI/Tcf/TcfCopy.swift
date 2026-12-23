import Foundation

/// English fallbacks, used only when the config's `tcf.copy` has no usable value (the
/// server value is preferred). Official GVL text never passes through this table.
/// The `tcf.native.*` keys are the final copy (lib/tcf/native-app-copy.json, `en`).
/// The keys in `served` are the web banner's TCF texts, which the server sends translated
/// (lib/tcf/native-layer-copy.ts); their fallbacks are the web English.
enum TcfCopy {
    /// Local key -> the key the server sends the web text under.
    static let served: [String: String] = [
        "consent": "tcfLayer2.consentLabel",
        "nonTcfVendors": "tcfLayer2.nonTcfVendorsHeader",
        "objectAll": "tcfLayer2.objectAllLabel",
        "withdrawAll": "tcfLayer2.withdrawAllLabel",
        "liExplanation": "tcfLayer2.legitimateInterestNotice",
        "specialPurposesNotice": "tcfLayer1.specialPurposesNotice",
        "layer2SpecialPurposesNotice": "tcfLayer2.specialPurposesNotice",
        "layer2ConsequencesNotice": "tcfLayer2.consequencesNotice",
    ]
    /// Published value unless empty or still a TODO/DRAFT placeholder; otherwise the fallback.
    static func text(_ key: String, copy: [String: String]) -> String {
        for candidate in [served[key], key].compactMap({ $0 }) {
            if let value = copy[candidate], !value.isEmpty, !value.contains("TODO("), !value.contains("DRAFT-COPY") { return value }
        }
        return fallback[key] ?? key
    }
    static let fallback: [String: String] = [
        "title": "Privacy choices", "acceptAll": "Accept all", "rejectAllLabel": "Reject all",
        "save": "Save choices", "back": "Back", "close": "Close",
        "withdrawAll": "Reject all", "objectAll": "Object to all",
        "tcf.layer1.title": "We use cookies",
        "vendorCountText": "We and our {count} partner|We and our {count} partners",
        "storageAndDataText": "store and/or access information on your device, such as cookies and unique identifiers, and process personal data such as browsing data.",
        "vendorListLinkLabel": "See our partners",
        "purposesHeading": "With your consent or on the basis of legitimate interest, they use your data for:",
        "specialFeaturesHeading": "With your consent, they may also use:",
        "specialPurposesNotice": "Some partners use your data for these purposes without asking for your consent, and you cannot object to it:",
        "layer2SpecialPurposesNotice": "Your choices about partners apply only to purposes and special features. Partners process your data for special purposes without your consent, and you cannot object to this processing. Special features may be used for Special Purpose 1 (Ensure security, prevent and detect fraud, and fix errors) regardless of your choice about special features.",
        "layer2ConsequencesNotice": "If you consent, partners may use your data for the purposes you accept, for example to show you personalised ads and content. If you do not consent, or withdraw your consent later, your access is not limited; partners will not use your data for those purposes on the basis of consent, so ads and content may be less relevant to you. Withdrawing consent does not affect processing that already took place.",
        "legitimateInterestNotice": "Some partners process your data on the basis of their legitimate interest. You can object to this at any time.",
        "legitimateInterestLinkLabel": "Review and object",
        "tcf.native.scopeNotice": "Your choices apply to this app.",
        "tcf.native.withdrawalLocation": "You can change or withdraw your choices at any time in {location}.",
        "tcf.native.storageDisclosure": "This consent tool stores these keys on your device for up to {days} days, together with a private record used to restore your choices: {keys}.",
        "tcf.native.notReady": "Privacy choices are currently unavailable. Please try again.",
        "tcf.native.privacyChoicesLocation": "Settings → Privacy choices",
        "tcf.native.manageOptions": "Manage options",
        "tcf.native.tv.qrUnavailable": "This link is too long for a QR code. Use the displayed address.",
        "tcf.native.tv.nextVendors": "Next partners",
        "tcf.native.tv.previousVendors": "Previous partners",
        "tcf.native.tv.reloadChoices": "Reload privacy choices",
        "tcf.native.withdrawalOnly": "Your choices cannot be shown while this device is offline. You can still withdraw your consent to all partners now.",
        "purposes": "Purposes", "vendors": "Partners", "specialFeatures": "Special features",
        "specialPurposes": "Special purposes", "features": "Features", "nonTcfVendors": "Other vendors (not part of the IAB Transparency and Consent Framework)",
        "additionalProviders": "Additional ad technology providers", "examplesLabel": "Examples",
        "consent": "Consent", "object": "Object to legitimate interest", "objected": "Objected", "notObjected": "Not objected",
        "consentCount": "{count} partner seeking consent|{count} partners seeking consent",
        "liCount": "{count} partner relying on legitimate interest|{count} partners relying on legitimate interest",
        "privacyPolicy": "Privacy policy", "liClaim": "Legitimate-interest explanation", "storage": "Device storage disclosure",
        "storageDisclosureHeader": "Storage used by this consent tool",
        "legitimateInterest": "Legitimate interest", "legalBases": "Legal bases", "retention": "Data retention",
        "dataCategories": "Categories of data", "storageDuration": "Maximum device storage duration",
        "nonCookieAccess": "Uses other means of device access", "yes": "Yes", "no": "No", "none": "None",
        "days": "{count} day|{count} days", "seconds": "{count} second|{count} seconds",
        "liExplanation": "Some partners process your data on the basis of their legitimate interest. You can object to this at any time."
    ]
}
