# Apple native TCF gate

State on 2026-12-03 (branch work for #4560/#4561, hosted run 47207916388): the macOS host suite
(178 tests), the simulator technical tests and all 33 policy UI tests pass on the iPhone simulator,
and the exporter accepted the iPhone evidence. On the iPad one policy test (`NwP21`) hung once. No
evidence set has been promoted yet. Everything below "Owner Mac commands" predates that and is kept
for the commands.

## Hosted Mac runs (read before dispatching `ios-sdk.yml` with `macos: true`)

A hosted macOS minute costs ten Linux minutes, and the repository is private, so they are billed.
On 2026-12-03 thirteen Mac runs (about 190 runner minutes) were spent finding one problem per run,
because the evidence script stopped at the first failing stage and uploaded nothing on failure.
The setup now works the other way round. Keep it that way.

**Before a Mac run, on Linux (free):**

1. `node --test sdks/ios/scripts/evidence-preflight.test.mjs` reads the Swift sources, the
   XcodeGen spec and the fixtures: every accessibility identifier and phrase a policy test asks
   for is rendered by the SDK, every form screenshot is captured once by the right test class,
   every bundled file exists, and the offline vendor data has what the tests rely on.
2. `sdks/ios/scripts/typecheck-ui-tests.sh` (needs a Swift toolchain, e.g. the `swift:6.0.3`
   image) parses all Swift, including the SwiftUI and XCUITest files Linux never builds, and
   type-checks the policy UI tests against a stand-in for the XCUITest API
   (`scripts/linux/XCUITestApiStub.swift`).

In CI the `parity` job runs 1 and the `linux` job runs 2, and the `swift` (Mac) job has
`needs: [parity, linux]`: a Mac never starts on something Linux can already reject. Neither check
can tell whether a test passes on a simulator (layout, scrolling, timing, the accessibility audit).

**What one Mac run gives you.** `scripts/evidence.sh`:

- checks tools, fixtures and both simulators (it boots them) before any build, and lists
  everything that is missing at once;
- builds the sample and runs one policy test as a smoke test. If the first layer does not open,
  the other 32 policy tests are not run (each would wait 30 seconds for it, on both devices);
- otherwise runs the technical and the policy stage on the iPhone and the iPad to the end, whatever
  fails, then the exporter, which also lists every problem it finds instead of the first;
- ends hung tests after 7 minutes (10 at most) with a spindump in the result bundle;
- writes the full xcodebuild logs to `logs/` and prints only result lines;
- always writes `diagnostics/`: `summary.md` (every bundle, each failed test with its messages,
  all accessibility audit lines), the raw results, the screenshot and text attachments, and the attachments of failed
  tests again under `failures/`. XCTest takes a screenshot when a UI test fails, so the screen at
  the moment of failure is in there.

The workflow uploads `ios-evidence-diagnostics` on every run (3 days), `ios-evidence-xcresults`
only when the run failed (1 day; a full run's bundles are over 1 GB), and `ios-native-tcf-evidence` only after a clean run of both stages. The summary is
also on the run page.

**Rules for a rerun.** Read `summary.md` and the failure screenshots first. Fix everything the run
showed, run both Linux checks, then dispatch once. To re-run only what failed, set
`evidence_stages` to `technical` or `policy` and turn `host_tests` off; a stage-only run never
promotes evidence. Don't dispatch to test a guess that the artifacts can already answer.

**Diagnosing one test.** Don't repeat a full run to look at one failure. Dispatch with
`evidence_only` set to the test (for example `CookieBeamTcfPolicyTests/NwP21InitialDefaultsTests`),
`evidence_devices` set to the device it failed on and `host_tests` off: that builds the sample and
runs that one test, a few minutes in all. While any test runs, the script watches the sample app;
if it spins or stops going idle, its call stacks are written to `diagnostics/hang-<stage>-<n>.txt`.
Such a run never produces evidence.

**What the simulator build needs (each cost a run to learn):**

- *Keychain.* The TCF journal lives in the Keychain. An unsigned simulator app
  (`CODE_SIGNING_ALLOWED=NO`) has no application identifier, every Keychain read fails, the journal
  reads as unreadable and no layer opens. The sample is therefore signed to run locally
  (`CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=-`, no team, no certificate). The package's own test
  bundles stay unsigned; tests there that build a `TcfConsentModel` pass an in-memory journal
  (`TcfConsentModel(consent:persistence:)`, see `DormancyTests`).
- *Vendor data.* The evidence renders the live validation banner (owner decision 2026-12-03):
  `CB_TCF_EVIDENCE_SOURCE=live`, the default, makes the policy tests fetch the banner's published
  production environment from the server. That needs `NATIVE_TCF_ENABLED` on the server and a banner
  that applies TCF to all visitors (hosted runners sit outside the EEA and get `gdprApplies` false
  otherwise); the script's preflight asks the server for exactly that before any build and names
  what is missing. `offline` (`COOKIEBEAM_TCF_SUBMISSION=1`, DEBUG builds only) serves the committed
  IAB GVL v186 snapshots and nine vendors (1, 2, 4, 10, 11, 14, 20, 28, 52) from the sample itself,
  to diagnose UI or test problems without the server; it never produces evidence. Open: the server
  sends no non-TCF vendors to apps (`nonTcfVendors` is always empty), so NW-P16 has nothing to show
  from a live banner.
- *SwiftUI toggles in XCUITest.* A tap on the row's centre hits the label and does not flip the
  switch, and a row can report `isHittable == false` while fully on screen. Use the helpers in
  `TcfPolicyTest` (`flip`, `visible`), not `tap()` and `isHittable`.
- *Text expectations* are checked against the shipped English copy by the Linux preflight, and
  `requireText` prints what the element really says.

**Open findings** (on #4560): the intermittent iPad hang in `NwP21` after a swipe in the secondary
layer; an intermittent Dynamic Type finding on the partner-count links at the largest text size
(tolerated only when the row is cut off by the scroll edge, with the frame logged, until a run
confirms that explanation); an element-less element-detection finding on the legitimate-interest
page; and whether an app whose banner is not allow-listed should stay category-only even when the
Keychain is unreadable (today it reports not ready).

## Owner Mac commands

First merge the latest Foundation. Its cloud gate must commit the full mirror
fixtures, generated reference expectations and production engine resource:

```sh
git fetch origin
git merge --no-edit origin/feat/tcf-native-foundation
TCF_GVL_PUBLIC_BASE_URL="<public CookieBeam CDN GVL directory>" pnpm exec tsx scripts/tcf/snapshot-full-gvl.ts
UPDATE_TCF_CORPUS=1 pnpm exec vitest run tests/unit/tcf/native-corpus.test.ts tests/unit/tcf/layer-models.test.ts tests/unit/tcf/decode-corpus.test.ts
node scripts/tcf/build-apple-engine.mjs
node scripts/tcf/build-apple-engine.mjs --test-identity
```

Generation belongs on Foundation; review and merge those changes rather than
committing them on the iOS branch. The production resource must never contain the
test identity. The separate test engine lives only in `.tmp/tcf/`.

On an owner Mac with Xcode 16+ and XcodeGen, from repository root:

```sh
node scripts/tcf/build-apple-engine.mjs --check
node scripts/tcf/build-apple-engine.mjs --test-identity
cd sdks/ios
swift build --build-tests
swift test
swift package dump-package > /tmp/cookiebeam-ios-package.json
node ../../scripts/sdk/check-no-test-deps-published.mjs --swift-package /tmp/cookiebeam-ios-package.json
plutil -lint Sources/CookieBeam/PrivacyInfo.xcprivacy
xcodebuild -scheme CookieBeam -destination 'generic/platform=iOS Simulator' -quiet build
xcodebuild -scheme CookieBeamUI -destination 'generic/platform=iOS Simulator' -quiet build
xcrun simctl list devices available
CB_IOS_PHONE_DESTINATION='platform=iOS Simulator,id=<iPhone UDID>' CB_IOS_IPAD_DESTINATION='platform=iOS Simulator,id=<iPad UDID>' scripts/evidence.sh
```

Run serially. `UserDefaults.standard` is process-global. The simulator gate is
mandatory: Prebid is intentionally excluded on the macOS host and Linux. It uses
Prebid 3.4.1's public GDPR, TC String, purpose-consent and device-access getters.
The script uses the generated Swift-package scheme `CookieBeam-Package`; verify
it with `xcodebuild -list` on the owner Xcode version if scheme discovery differs.

With `COOKIEBEAM_TCF_SUBMISSION=0` the real validation banner must publish the expected
English/German official texts and test selection, including non-TCF vendors, LI claims, special
features, retention and data categories. By default the policy tests use the offline submission
data described under "Hosted Mac runs". The sample's policy tests assert actual identity 4094 in
both modes. No test-only identity enters the sample.

The validation banner `2a7ccf5b-eecd-457d-b09e-684195483e6b` is allow-listed in `CmpIdentity.swift`
and the bundled engine (`native-cmp-identity.ts`) since #4561. Since #6316, every banner resolves
CMP 526; TCF runs wherever the app sets `TcfOptions(enabled: true)`. The
German GVL snapshot (`full-snapshot-de.json`) is committed since #3611 and bundled into the sample.
These gates only run in the macOS job (off unless `IOS_MACOS_CI` is true or the run is dispatched
with `macos: true`) and in owner runs of `evidence.sh` / `run-instrumented.sh apple-*`.

A successful `evidence.sh` promotes `ios-phone/` and `ipados/` into `evidence/`
with per-test PNGs, supplementary frames, C6 manifests and technical answers.
It retains source xcresults, logs and diagnostics in a fresh `.tmp/ios-evidence.*/` directory
(or in `CB_TCF_EVIDENCE_RUN`). Review
images before submission; archive previous evidence folders before a rerun. Keep results for failed runs for diagnosis;
remove run directories and generated Xcode/DerivedData artifacts after handoff.
No image is accepted unless its own test passed. Missing, skipped and expected
failure cases fail export. Screenshots must be PNG and smaller than 10 MB.

T089-I, T109-I and T125-I remain execution gates until the corresponding policy
cases and technical key-update tests pass. The German supplementary image is
`NW-P14-de.png` (T127-I). Accessibility audits run at accessibility XXXL, which
exceeds the 200% requirement; review screenshots for clipping as well.

Session ownership excludes `sdks/ios/README.md`; the Foundation/orchestrator lane
should link this gate guide from that README. No release, publication, simulator
installation or evidence upload has been performed by the implementation lane.

## Optional bundled snapshot (T161-I)

The sample reads `Resources/cookiebeam-tcf-snapshot.json` unchanged into
`TcfOptions.bundledSnapshot`. It never refreshes acquisition timestamps or builds
a second GVL repository. Foundation owns validation, freshness and supersession.
To prepare a real snapshot before generating the sample Xcode project:

```sh
mkdir -p sdks/ios/Examples/CookieBeamSample/Resources
node scripts/sdk/tcf-snapshot.mjs 'https://cookiebeam.com/api/v1/mobile/tcf/gvl?bannerId=2a7ccf5b-eecd-457d-b09e-684195483e6b&env=staging&lang=en' sdks/ios/Examples/CookieBeamSample/Resources/cookiebeam-tcf-snapshot.json
```

Do not commit that acquired resource (`Resources/` is git-ignored). Without it the
sample still builds: `project.yml` lists `Resources` as an optional directory source,
which XcodeGen drops when the directory is absent, and the app then passes no
snapshot. The CI device run (`run-instrumented.sh apple-ios|apple-tvos`) bundles no
snapshot, like the Android sample, and parity mode (`COOKIEBEAM_TCF_FIXTURE=1`)
ignores one if present, so that run needs no production endpoint. A stale/malformed snapshot must remain
NOT_READY offline; it must not yield a fabricated current presentation. The core
snapshot-to-presentation adapter is still a Foundation blocker. The UI gate pins
that missing snapshots cannot fall through to categories.

## T152-I app-size gate (unmeasured)

The orchestrator must prepare a **verified pre-TCF** sample baseline with the same
app content, Release configuration, arm64 device architecture, toolchain and
signing setting. `enabled: false` in the new SDK is not a size baseline: dormant
code is still linked. The shared aggregation script is owned by T152-O and does
not exist in the current Foundation base.

Build each prepared sample from its own worktree on the owner Mac:

```sh
xcodegen generate
xcodebuild build -project CookieBeamSample.xcodeproj -scheme CookieBeamSample -configuration Release -destination 'generic/platform=iOS' -derivedDataPath /tmp/cookiebeam-size-baseline CODE_SIGNING_ALLOWED=NO
xcodebuild build -project CookieBeamSample.xcodeproj -scheme CookieBeamSample -configuration Release -destination 'generic/platform=iOS' -derivedDataPath /tmp/cookiebeam-size-tcf CODE_SIGNING_ALLOWED=NO
```

Run the first build in the baseline sample directory, the second in the TCF
sample directory. Then, from the iOS branch's repository root:

```sh
python3 sdks/ios/Examples/Validation/measure-size.py --baseline /tmp/cookiebeam-size-baseline/Build/Products/Release-iphoneos/CookieBeamSample.app --tcf /tmp/cookiebeam-size-tcf/Build/Products/Release-iphoneos/CookieBeamSample.app --baseline-commit '<verified pre-TCF SHA>' --tcf-commit "$(git rev-parse HEAD)" --report /tmp/cookiebeam-ios-size.json
```

The report includes complete file sizes/hashes, Xcode version and source commits.
It checks a conservative 300,000-byte uncompressed app-bundle delta; cached GVL
files outside the app are absent naturally. Bundled snapshots remain included and
visible. This is not an App Store compressed-download-size measurement. Review
comparability and record measured numbers in research.md R1 through its owner.
No size number has been observed by session 2.
