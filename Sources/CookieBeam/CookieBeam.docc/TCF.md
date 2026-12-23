# Native TCF on iOS and iPadOS

Use the SDK-owned native presentation for TCF decisions. Apps can read status and
consent, reopen privacy choices, and clear TCF keys explicitly. Apps cannot set a
TC String, choose a CMP identity, replace the public in-app store, or hide policy
controls. The UI uses SwiftUI; the packaged synchronous encoder uses JavaScriptCore.
It does not load a website or execute remote JavaScript.

> Implementation status: this session's UI and tests are authored, not validated
> on a Mac. Foundation still needs the immutable presentation snapshot, active
> validation identity boundary, resolved display-language bridge and final copy.
> Active TCF presentation returns `presentationUnavailable` until those are wired.
> This article describes the integration surface; it is not a release claim.

## Create one enabled instance

On the main actor, create the core and `TcfConsentModel` before the first refresh.
Keep both alive for the app session. The UI model installs the standard-defaults
writer and private journal before configuration or consent is published.

```swift
import CookieBeam
import CookieBeamUI

let consent = try CookieBeamConsent(
    options: CookieBeamOptions(publicBannerId: publicBannerId,
                               environment: "production",
                               language: Locale.preferredLanguages.first),
    storage: KeychainConsentStorage(),
    api: HttpConsentApi(apiKey: consentWriteOnlyKey),
    tcf: TcfOptions(enabled: true,
                    privacyChoicesLocation: privacyChoicesLocation,
                    bundledSnapshot: bundledSnapshotJSON)
)
let model = try TcfConsentModel(consent: consent)
```

`privacyChoicesLocation` describes the actual app settings route in the visitor's
language. It is not a URL. Supply the unmodified optional snapshot produced by
`scripts/sdk/tcf-snapshot.mjs`; omit it when no snapshot is bundled. Its acquisition
time remains fixed. A stale bundle does not become fresh when the app launches.

Only one TCF-enabled core instance can exist per process, including across banner
IDs or environments. A second throws `CookieBeamConsentError.tcfAlreadyEnabled`.
Category-only instances remain usable. Do not construct multiple UI models for
one enabled core; platform installation is a one-time operation.

Every banner resolves CMP 526, the same identity as the web CMP (IAB Europe
lists 526 for "Native App (Mobile)" since 2026-12-17). TCF runs only in apps
that create a core with `TcfOptions(enabled: true)`. The validation identity
4094 is reachable only with an explicit nil production ID; there is no
app-supplied identity override. Preview test identity 4095 belongs only to
isolated test engines and must never be included in the sample or a release.

## Present and reopen

Attach the native presentation hook to the app's main content and put the settings
button in a top-level settings screen:

```swift
ContentView()
    .cookieBeamConsent(model: model)
    .task {
        _ = try? await consent.refresh()
        model.showBannerIfNeeded()
    }

PrivacyChoicesButton(model: model)
```

Handle refresh failures in the app's normal retry flow. A failed refresh does not
permit a vendor SDK to start. `showBannerIfNeeded()` and `presentPrivacyChoices()`
return whether a presentation was requested. `model.lastError` distinguishes
`notReady` and `presentationUnavailable`; it never exposes TC Strings or raw key
values. `presentPrivacyChoices()` opens current choices in the secondary layer.
Closing it discards unsaved edits. There is no first-launch dismissal that counts
as a choice.

The user can always withdraw. When consent is stored but the layers cannot be
shown (the cached GVL is more than 7 days old or missing and the device is
offline), `presentPrivacyChoices()` opens a withdrawal-only dialog instead: it
offers "Withdraw consent to all" and Close, nothing that grants. With a cached
GVL the stored choices are re-encoded with every consent removed; with none, the
TC String and consent keys are removed. The status stays NOT_READY until a fresh
GVL arrives.

AWAITING_ACTION routes to full-screen TCF. DORMANT and NOT_APPLICABLE use ordinary
category consent. NOT_READY blocks TCF presentation and consent-dependent access.
A missing TCF snapshot never falls through to the category banner. CURRENT does
not automatically reopen the UI.

Accept all and Reject all on the initial layer use consent screen 1. Save, Object
to all and withdrawal use screen 2. Reject all and Withdraw consent to all clear
consent and special-feature opt-ins while preserving eligible unobjected
legitimate interest. Object to all clears the LI sets explicitly. Purpose choices
do not cascade into vendor choices.

## Read consent and gate a vendor

`consent.tcfStatus` and `consent.tcData` are thread-safe snapshots. The latter is
nil while unavailable, or contains the latest committed sets and optional TC
String. `tcDataUpdates` and `tcfStatusUpdates` are asynchronous streams that emit
the current value followed by changes. Own and cancel observer tasks with the app
component that uses them. The UI model exposes main-actor `status` and `data`.

```swift
let allowed = consent.tcfStatus == .current
    && consent.tcData?.purposeConsents.contains(requiredPurposeId) == true
    && consent.tcData?.vendorConsents.contains(vendorId) == true
```

Use the legal basis relevant to that vendor and purpose. Do not treat a category
boolean, a nonempty TC String, or a purpose bit alone as vendor consent. Apply
updates when choices change; stop the local integration after withdrawal or when
status becomes NOT_READY. The sample demonstrates a local stand-in, not a real ad
request.

## Storage and recovery

Public IABTCF keys are typed values in `UserDefaults.standard`, visible to external
SDKs. Only the first three identity/applicability keys may exist before an
explicit action. The adapter writes the TC String last, after stale removals and
all other replacement values. Only observation of that key guarantees a complete
new snapshot; generic defaults notifications can observe intermediate writes.
Phone/tablet do not publish CTV GPP keys.

The private Keychain journal precedes public writes and records a generation. A
pending generation is reconciled on the next launch. An unreadable journal causes
no public mutation. Do not clear valid keys at startup or after an error.
`try consent.clearTcfKeys()` is an explicit reset operation, not a routine error
handler. It works even when TCF is off in the options, for example after an app
turns TCF off, and it never removes another CMP's keys. Which public keys it
removes depends on the stored `IABTCF_CmpSdkID`:

- a CookieBeam CMP ID: every `IABTCF_*` key (and `IABGPP_2_TCString` on Apple TV);
- another CMP's ID: no public key at all, even ones this SDK wrote earlier;
- absent: only the keys the private record lists as written by this SDK.

The private record is removed in every case. Constructing the SDK never clears
anything. Never log TC Strings, key values, or raw error objects that may contain
those values.

The current Foundation snapshot must include saved Additional Consent provider
choices before the UI may present an editable provider section. TcData alone is
not a complete presentation model. Official GVL text and its resolved language
must come from the same snapshot used by the action encoder.

## Validation

`Examples/Validation/GATES.md` contains exact Mac and cloud commands, simulator
requirements, the real Prebid consumer gate, evidence export and bundled-snapshot
instructions. Mac host tests alone do not run iOS-only Prebid. The evidence script
requires both iPhone and iPad destinations and rejects missing or failing cases.
Native copy comes from the config's `tcf.copy`; its fallbacks are final English. No
screenshots, size measurements or runtime pass results were produced on the Linux
implementation VM.
