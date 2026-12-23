# ``CookieBeam``

Native consent for iOS apps, driven by the same published banner as your website.

## Overview

The SDK reads the published banner configuration from `GET /api/v1/mobile/config`
(contract `schemaVersion` 1), decides whether the app must ask for consent, stores the
decision on the device, posts it to `POST /api/v1/consent/log` with `platform: "ios"` and
maps it to Google Consent Mode v2 for Firebase Analytics.

It is a preview and mirrors the Android core (`sdks/android/consent-core`) one-for-one: the
same decision rules, the same storage layout and the same consent log.

```swift
import CookieBeam

let consent = CookieBeamConsent.create(
    options: CookieBeamOptions(
        publicBannerId: "PUBLIC_BANNER_ID",
        language: Locale.preferredLanguages.first
    ),
    apiKey: nil // or a key with only the consent:write scope
)

consent.addListener { effective in
    applyConsent(effective.grantedCategories)          // start or stop your SDKs
    if effective.consentMode.enabled { applyFirebaseConsent(effective.consentMode) }
}

Task {
    let effective = try await consent.refresh()
    if effective.decision.needsBanner { await MainActor.run { showConsentSheet = true } }
}
```

## Topics

### Essentials

- <doc:WhenToAsk>
- ``CookieBeamConsent``
- ``CookieBeamOptions``
- ``EffectiveConsent``

### Configuration contract

- ``MobileConfig``
- ``ConsentCategory``
- ``Regional``
- ``ConsentModel``

### Decisions and storage

- ``ConsentDecider``
- ``BannerDecision``
- ``BannerReason``
- ``ConsentState``
- ``ConsentMethod``
- ``ConsentStorage``
- ``KeychainConsentStorage``
- ``UserDefaultsConsentStorage``
- ``InMemoryConsentStorage``

### Google Consent Mode and Firebase

- <doc:FirebaseConsentMode>
- ``ConsentModeKey``
- ``ConsentModeState``
- ``ConsentModeMapper``

### App Tracking Transparency

- <doc:AppTrackingTransparency>

### Network

- ``ConsentApi``
- ``HttpConsentApi``
- ``ConsentLogRequest``
- ``ConsentLogResult``
- ``ConfigFetchResult``
