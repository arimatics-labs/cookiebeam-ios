# CookieBeam iOS SDK (preview)

Native consent for iOS apps, driven by the same published banner as your website
(GitHub issue #1311). This directory is a standalone Swift package with no third-party
dependencies; the web app's TypeScript tooling does not build it.

It mirrors the Android core in `sdks/android/consent-core` one-for-one: the same v1 config
contract, decision rules, storage layout (`cookiebeam.<publicBannerId>.<env>.*`, same JSON),
consent log and Consent Mode v2 mapping.

| Product | Status | Contents |
| --- | --- | --- |
| `CookieBeam` | Preview | Config fetch and parse, "do we need to ask?" logic, Keychain / UserDefaults storage, consent log sync with retry (`consentId`, `method`, `collectionMethod`, optional signed receipts), Consent Mode v2 mapping for Firebase, `ConsentUi` view models, `CookieBeamConsent` facade. DocC articles on Firebase and App Tracking Transparency. Privacy manifest. |
| `CookieBeamUI` | Preview | Minimal SwiftUI consent sheet (first layer and preferences) rendered from the config. |
| `CookieBeamSample` | Sample | SwiftUI app; runs offline on a demo config, or against a real banner with `COOKIEBEAM_BANNER_ID`. |

Requirements: iOS 15+, Swift 5.9+ (Xcode 15+). macOS 12 is declared only so `swift test` runs on a Mac.

## Build and test

```sh
cd sdks/ios
swift build --build-tests   # also compiles the sample app (as a macOS executable)
swift test
```

On Linux, `Package.swift` leaves out the SwiftUI targets (`CookieBeamUI`, the sample app and
their tests), so `swift build --build-tests && swift test` there builds and tests the headless
core. `.github/workflows/ios-sdk.yml` has three jobs:

- `linux` runs that core build and `swift test` in the official `swift:6.0.3-noble` container on
  the self-hosted runners. It does not cover CookieBeamUI, the sample app or the Keychain.
- `swift` runs the full `swift test` and an iOS-simulator build on `macos-latest`. GitHub-hosted
  jobs are refused because of the Actions billing problem in #1664, so it runs only when the
  repository variable `IOS_MACOS_CI` is `true` or on a manual run with `macos: true`.
- `parity`: `node sdks/ios/scripts/check-parity.mjs` (also run by `tests/unit/mobile/ios-sdk-parity.test.ts`
  and the workflow's self-hosted `parity` job) checks on Linux that the Swift sources match the
  Android core: Consent Mode keys and Firebase names, banner reasons, consent methods, platforms,
  storage keys, versions, the shared fixtures, and that every Android test has an iOS test
  marked `// android: <test name>`.

### Fixtures

Every SDK reads the same fixtures in `sdks/contract/fixtures/` (see `sdks/contract/README.md`):
the config fixtures generated from the server code and checked by
`tests/unit/mobile/mobile-config-contract.test.ts`, the cross-SDK conformance cases
(`ConformanceTests` runs both files) and the consent-log request and response examples
(`ConsentSyncTests`). The Swift tests read them through `#filePath` (see
`Tests/CookieBeamTests/Fixtures.swift`); `COOKIEBEAM_FIXTURES_DIR` overrides the directory.

### Simulator parity (iPhone and Apple TV)

`scripts/sdk/run-instrumented.sh apple-ios|apple-tvos` (jobs `apple-ios` and `apple-tvos` in
`.github/workflows/sdk-instrumented.yml`, behind the same `SDK_INSTRUMENTED_CI` / manual gate as the
wrapper jobs) needs macOS with Xcode, XcodeGen, Node and `pnpm install`:

```sh
COOKIEBEAM_TEST_DEVICE=<booted iPhone or Apple TV simulator UDID> bash scripts/sdk/run-instrumented.sh apple-ios   # or apple-tvos
```

It first replays the phone corpus through the real `UserDefaults`/Keychain adapter
(`CorpusLifecycleTests`), then runs the sample's `ParityUITests` (schemes `CookieBeamParity` and
`CookieBeamParityTV`). The tests launch the sample in its DEBUG-only parity mode
(`COOKIEBEAM_TCF_FIXTURE=1`: no network, the corpus config and GVL from `sdks/contract/fixtures/tcf`,
and the corpus clock), show the first layer, Accept all, Reject all, reopen and close, relaunch,
and compare every stored `IABTCF_*`/`IABGPP_*` key with `cases.json`. On Apple TV they use only the
Siri Remote (focus moves, Select, Menu). `bash scripts/sdk/run-instrumented.sh preflight apple-ios`
checks the entrypoints without any toolchain.

## Usage

```swift
import CookieBeam
import CookieBeamUI

let consent = CookieBeamConsent.create(
    options: CookieBeamOptions(
        publicBannerId: "PUBLIC_BANNER_ID",
        language: Locale.preferredLanguages.first
    ),
    apiKey: consentWriteKey          // consent:write only; nil disables logging
)

consent.addListener { effective in
    applyConsent(effective.grantedCategories)            // start/stop your SDKs
    if effective.consentMode.enabled { applyFirebaseConsent(effective.consentMode) }
}

let effective = try await consent.refresh()              // ETag-revalidated, cached offline
if effective.decision.needsBanner { showConsent = true }

// SwiftUI, with `sheetModel = ConsentSheetModel(consent: consent)` kept in a @StateObject:
// .cookieBeamConsentSheet(isPresented: $showConsent, model: sheetModel)

// Or headless, from your own UI:
try await consent.acceptAll()
try await consent.rejectAll()
try await consent.save(["analytics": true, "marketing": false])
```

When the banner must be shown (`BannerDecision.reason`): `noStoredConsent`, `revisionChanged`,
`regionalRuleChanged`, `expired`, `newCategories`, `autoGrantNotApplicable`; `hiddenRegion` and
`upToDate` need no banner. In a region that hides the banner, a valid choice the user made (for
example in the preferences screen) reports `upToDate` and wins over the region's auto-grant until
it expires. See the `WhenToAsk` DocC article.

Listeners run on the task that made the change; hop to the main actor before touching UI.

## Firebase Consent Mode v2

`ConsentModeState.toFirebaseConsent()` returns the four types Firebase Analytics accepts, keyed by
the iOS `ConsentType` raw value. The SDK does not depend on Firebase; the bridge is three lines in
your app (see the `FirebaseConsentMode` DocC article):

```swift
var settings: [ConsentType: ConsentStatus] = [:]
for (type, granted) in state.toFirebaseConsent() { settings[ConsentType(rawValue: type)] = granted ? .granted : .denied }
Analytics.setConsent(settings)
```

Firebase keeps the consent it was last given across launches. Before the first `refresh()`
completes, and whenever a refresh fails (`addConfigUnavailableListener`, or
`addListener(_:onConfigUnavailable:)`), apply `consent.fallbackConsentMode()`: the stored decision
when it is still current under the cached config, otherwise everything denied.

## App Tracking Transparency

Show the CookieBeam consent UI first and the ATT prompt only afterwards, and only when a
tracking category is granted. `consentMode.limitedByTrackingAuthorization(_:)` denies the three
ad keys unless ATT is authorized. The SDK never imports `AppTrackingTransparency` or reads the
IDFA. See the `AppTrackingTransparency` DocC article.

## Storage

`ConsentStorage` is a string key-value protocol.

- `KeychainConsentStorage` (default for `create`): generic-password items,
  `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, never synced. Keychain items survive app
  deletion on iOS, so a reinstall keeps the earlier decision (still subject to revision, region
  and expiry checks); call `reset()` on first launch if your notice promises otherwise.
- `UserDefaultsConsentStorage`: removed with the app; an App Group suite shares consent with
  extensions.
- `InMemoryConsentStorage`: tests and previews.

## API key

The config endpoint needs no key. The consent log needs one with the `consent:write` scope. A key
compiled into an app can be extracted, so use a dedicated key with only that scope, or construct
`CookieBeamConsent` with your own `ConsentApi` that relays logs through your backend. Unsent records sit in an ordered queue of at most 20; when it's full the oldest record is
dropped so the newest decisions are preserved. Each record carries a stable `Idempotency-Key`
across retries, so the server stores it exactly once. Failed posts (network errors, HTTP 429 or
5xx) stay in the queue and are retried on the next `refresh()`. A `409` with code
`idempotency_in_progress` (the server is still processing an earlier send of the same record) is
kept and retried after `Retry-After` (default 1 s, capped at 5 min). Other 4xx and "not stored"
(monthly limit) records are dropped. `HttpConsentApi` sends the key automatically; a custom
`ConsentApi` can implement `logConsent(_:idempotencyKey:)` to forward it to your backend (the
default calls the keyless method, so existing relays keep working).

Each record carries the device's random `consentId` (never derived from a device identifier),
`method` and `collectionMethod`. Pass `ConsentSource.preferences` or `.api` to `acceptAll`,
`rejectAll` or `save` when the choice was not made on the first layer. With
`CookieBeamOptions(requestReceipts: true)` the consent log returns a signed receipt (receipt v6,
`cb-consent-receipt+jws`) for each stored choice; `lastReceipt()` returns the latest one. Its
audience is the banner's primary domain, or `receiptAudience` if that is one of the banner's
domains. `HttpConsentApi` refuses a non-`https` base URL other than a loopback test server.

## Privacy manifest

`Sources/CookieBeam/PrivacyInfo.xcprivacy` declares: no tracking, no tracking domains; "other data"
(consent choices) collected for app functionality and not linked to identity; the UserDefaults
required-reason API (`CA92.1`). It is a draft for counsel to confirm (owner checklist below).

## Not in this preview

- UIKit view controller (SwiftUI only so far; host it with `UIHostingController`).
- `IABTCF_*` / `IABGPP_*` values in `UserDefaults` (#1309): CookieBeam is IAB-registered as CMP 526 for native mobile apps since 2026-12-17; every banner resolves 526 when `TcfOptions(enabled: true)` is set.
- Cross-device sync through the subject APIs: needs a secure app identity design.

## Publishing (owner)

Not published anywhere yet. Swift Package Manager needs `Package.swift` at a repository root,
so SPM distribution needs a dedicated public repository (for example a `git subtree split
--prefix=sdks/ios` mirror) with semver tags. `CookieBeam.podspec` is a draft for that repository;
`pod lib lint` has not been run. Full list: `docs/roadmap/1311-ios-owner-checklist.md`.
