# App Tracking Transparency

How CookieBeam consent and Apple's App Tracking Transparency (ATT) prompt fit together.

## Overview

ATT and CookieBeam consent answer different questions:

- **ATT** (`ATTrackingManager.requestTrackingAuthorization`) is Apple's permission to track the
  user across other companies' apps and websites and to read the IDFA. Apple requires it for
  tracking, whatever your consent banner says.
- **CookieBeam consent** records the user's choice per purpose (analytics, marketing, …) under
  GDPR, CCPA and similar laws, and drives Google Consent Mode.

Neither replaces the other. Tracking needs both a granted category and ATT authorization.

## Recommended sequence

1. Call ``CookieBeamConsent/refresh()`` and, if ``BannerDecision/needsBanner`` is true, show
   the consent UI first. Do not show the ATT prompt on top of it.
2. Show the ATT prompt only after the consent decision, and only when a category that needs
   tracking (usually `marketing`) is granted. If the user refused it, do not ask.
3. Do not steer: no custom pre-prompt that suggests ATT is required, and no app features gated
   on either answer. Check the current App Store Review Guidelines (section 5.1) before release.
4. Treat ATT `.denied`, `.restricted` and `.notDetermined` as "no tracking": do not read the
   IDFA and do not pass identifiers to ad SDKs, even when `marketing` is granted.

## Consent Mode and ATT

``ConsentModeState/limitedByTrackingAuthorization(_:)`` is a conservative helper that denies
`ad_storage`, `ad_user_data` and `ad_personalization` unless ATT is authorized:

```swift
import AppTrackingTransparency

let authorized = ATTrackingManager.trackingAuthorizationStatus == .authorized
applyFirebaseConsent(effective.consentMode.limitedByTrackingAuthorization(authorized))
```

Whether ATT denial must also deny `ad_user_data` and `ad_personalization` for your use of
Google's ad products is a decision for you and your counsel; the helper picks the stricter
reading. The SDK itself never imports `AppTrackingTransparency` and never reads the IDFA.

## Info.plist

If your app shows the ATT prompt, it needs `NSUserTrackingUsageDescription`. The CookieBeam SDK
does not require it.
