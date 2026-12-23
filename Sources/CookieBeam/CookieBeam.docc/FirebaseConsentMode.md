# Firebase and Google Consent Mode v2

Forward the consent state to Firebase Analytics.

## Overview

Each category in the config lists the Consent Mode v2 keys it grants.
``ConsentModeMapper/forCategories(_:granted:)`` turns granted categories into a full
``ConsentModeState``, and ``ConsentModeState/toFirebaseConsent()`` returns the four types
Firebase Analytics accepts, keyed by the raw value of the iOS `ConsentType`.

The SDK does not depend on Firebase. Add this to your app:

```swift
import FirebaseAnalytics
import CookieBeam

func applyFirebaseConsent(_ state: ConsentModeState) {
    guard state.enabled else { return }
    var settings: [ConsentType: ConsentStatus] = [:]
    for (type, granted) in state.toFirebaseConsent() {
        settings[ConsentType(rawValue: type)] = granted ? .granted : .denied
    }
    Analytics.setConsent(settings)
}
```

Call it from a listener on every change. Firebase keeps the consent it was last given across
launches, so at startup, before ``CookieBeamConsent/refresh()`` completes, apply
``CookieBeamConsent/fallbackConsentMode()``: the stored decision when it is still current under
the cached config, otherwise everything denied. Apply it again when a refresh fails, so a grant
from an earlier launch never outlives an expired or missing decision:

```swift
applyFirebaseConsent(consent.fallbackConsentMode())
consent.addListener({ effective in
    applyFirebaseConsent(effective.consentMode)
}, onConfigUnavailable: { _ in
    applyFirebaseConsent(consent.fallbackConsentMode())
})
try? await consent.refresh()
```

After a successful refresh, `try consent.effectiveConsent().consentMode` is the state to apply
(in an opt-in region before a choice this is the server's region-aware default). To keep Firebase denied before the SDK has run, also set the Firebase consent defaults
in `Info.plist` (`GOOGLE_ANALYTICS_DEFAULT_ALLOW_ANALYTICS_STORAGE` and the related ad keys) to
`false`.

`functionality_storage`, `personalization_storage` and `security_storage` are in
``ConsentModeState/toWireMap()`` for gtag/GTM-style consumers; Firebase Analytics has no
equivalent types.
