#!/usr/bin/env bash
# Owner Mac / gated macOS runner only. No fabricated images or success reports.
#
# One run shows every problem (Validation/GATES.md, "Hosted Mac runs"): every stage runs to the end on
# both devices even after a failure, full xcodebuild logs go to files, and a diagnostics folder
# (results per test, failure messages, every screenshot including the automatic failure ones) is
# written whatever the outcome. Evidence is promoted only when everything passed.
#
#   CB_TCF_EVIDENCE_STAGES   "technical policy" (default) or one of them, to re-run only what failed.
#                            Evidence is promoted only by a run of both stages.
#   CB_TCF_EVIDENCE_DEVICES  "ios-phone ipados" (default) or one of them.
#   CB_TCF_EVIDENCE_ONLY     one policy test to run alone, as xcodebuild names it, for example
#                            CookieBeamTcfPolicyTests/NwP21InitialDefaultsTests. A few minutes instead of
#                            a full run, to diagnose one failure; runs the policy stage only.
#                            Evidence is promoted only by a run of everything.
#   CB_TCF_EVIDENCE_SOURCE   "live" (default): the policy tests render the validation banner as the
#                            server publishes it (needs NATIVE_TCF_ENABLED on the server). "offline":
#                            the committed vendor list served by the sample, to diagnose without the
#                            server. Evidence is promoted only from a live run.
#   CB_TCF_EVIDENCE_ROOT     where validated evidence is promoted (default <repo>/evidence)
#   CB_TCF_EVIDENCE_RUN      folder for this run's results, logs and diagnostics; must not exist yet
#                            (default: a fresh <repo>/.tmp/ios-evidence.XXXXXX). CI sets it so the
#                            upload step knows where to look.
set -euo pipefail
[[ "$(uname -s)" == Darwin ]] || { echo 'Apple evidence requires macOS and Xcode.' >&2; exit 1; }
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
: "${CB_IOS_PHONE_DESTINATION:?Set platform=iOS Simulator,id=<iPhone UDID>}"
: "${CB_IOS_IPAD_DESTINATION:?Set platform=iOS Simulator,id=<iPad UDID>}"
: "${CB_TCF_TEST_ENGINE_PATH:=$ROOT/.tmp/tcf/apple-engine-test.js}"
export CB_TCF_TEST_ENGINE_PATH
STAGES=${CB_TCF_EVIDENCE_STAGES:-technical policy}
for STAGE in $STAGES; do
  [[ "$STAGE" == technical || "$STAGE" == policy ]] || { echo "Unknown stage $STAGE (technical, policy)." >&2; exit 2; }
done
DEVICES=${CB_TCF_EVIDENCE_DEVICES:-ios-phone ipados}
for PLATFORM in $DEVICES; do
  [[ "$PLATFORM" == ios-phone || "$PLATFORM" == ipados ]] || { echo "Unknown device $PLATFORM (ios-phone, ipados)." >&2; exit 2; }
done
ONLY=${CB_TCF_EVIDENCE_ONLY:-}
if [[ -n "$ONLY" ]]; then
  [[ "$ONLY" == CookieBeamTcfPolicyTests/* ]] || { echo 'CB_TCF_EVIDENCE_ONLY must name a test of CookieBeamTcfPolicyTests.' >&2; exit 2; }
  STAGES=policy
fi
has_stage() { [[ " $STAGES " == *" $1 "* ]]; }
SOURCE=${CB_TCF_EVIDENCE_SOURCE:-live}
[[ "$SOURCE" == live || "$SOURCE" == offline ]] || { echo "Unknown source $SOURCE (live, offline)." >&2; exit 2; }
VALIDATION_BANNER=2a7ccf5b-eecd-457d-b09e-684195483e6b
BASE_URL=${COOKIEBEAM_BASE_URL:-https://cookiebeam.com}

# --- Preflight: everything that can be known before a build, checked together. ---
PREFLIGHT=()
[[ -f "$CB_TCF_TEST_ENGINE_PATH" ]] || PREFLIGHT+=('The separate test engine is missing: node scripts/tcf/build-apple-engine.mjs --test-identity')
for TOOL in xcodegen python3 xcrun xcodebuild; do
  command -v "$TOOL" >/dev/null || PREFLIGHT+=("Missing tool: $TOOL")
done
xcrun xcresulttool version >/dev/null 2>&1 || PREFLIGHT+=('xcresulttool is unavailable (Xcode 16 or newer is required)')
# Bundled offline data of the sample (project.yml): a missing file fails the build 10 minutes in.
for FIXTURE in configs/validation-staging.json gvl/synthetic-v100.json gvl/full-snapshot.json gvl/full-snapshot-de.json cases.json; do
  [[ -f "$ROOT/sdks/contract/fixtures/tcf/$FIXTURE" ]] || PREFLIGHT+=("Missing fixture sdks/contract/fixtures/tcf/$FIXTURE")
done
# Live source: the server must serve this runner a TCF block that applies here (a runner outside the
# EEA gets gdprApplies false unless the banner applies TCF to all visitors), in both test languages.
if has_stage policy && [[ "$SOURCE" == live ]]; then
  for LANGUAGE in en de; do
    PROBLEM=$(curl -fsS -m 30 "$BASE_URL/api/v1/mobile/config?bannerId=$VALIDATION_BANNER&env=production&lang=$LANGUAGE" 2>&1 | python3 -c '
import json, sys
try: tcf = json.load(sys.stdin).get("tcf")
except ValueError as error: print("no JSON answer:", error); raise SystemExit
if not isinstance(tcf, dict): print("no tcf block (NATIVE_TCF_ENABLED off, or TCF not published on the banner)")
elif tcf.get("gdprApplies") is not True: print("gdprApplies is not true for this runner (the banner must apply TCF to all visitors)")
' 2>&1) || true
    [[ -z "$PROBLEM" ]] || PREFLIGHT+=("Live validation banner ($LANGUAGE): $PROBLEM")
  done
fi
udid() { sed -n 's/.*id=\([0-9A-Fa-f-]*\).*/\1/p' <<<"$1"; }
for DESTINATION in "$CB_IOS_PHONE_DESTINATION" "$CB_IOS_IPAD_DESTINATION"; do
  DEVICE=$(udid "$DESTINATION")
  if [[ -z "$DEVICE" ]]; then PREFLIGHT+=("Destination has no simulator id: $DESTINATION")
  # Boots the simulator and waits until it is usable; a broken runtime fails here, not mid-test.
  elif ! xcrun simctl bootstatus "$DEVICE" -b >/dev/null 2>&1; then PREFLIGHT+=("Simulator $DEVICE does not boot"); fi
done
EVIDENCE_ROOT=${CB_TCF_EVIDENCE_ROOT:-"$ROOT/evidence"}
for PLATFORM in ios-phone ipados; do
  [[ ! -e "$EVIDENCE_ROOT/$PLATFORM" ]] || PREFLIGHT+=("Archive existing $EVIDENCE_ROOT/$PLATFORM before a new run.")
done
if (( ${#PREFLIGHT[@]} )); then
  printf 'Preflight failed:\n' >&2; printf '  - %s\n' "${PREFLIGHT[@]}" >&2; exit 1
fi

cd "$ROOT"
# Never mix old screenshots with a new run. A successful run is explicitly promoted.
mkdir -p "$ROOT/.tmp"
if [[ -n "${CB_TCF_EVIDENCE_RUN:-}" ]]; then
  RUN=$CB_TCF_EVIDENCE_RUN
  [[ ! -e "$RUN" ]] || { echo "Run folder $RUN already exists." >&2; exit 1; }
  mkdir -p "$RUN"
else
  RUN=$(mktemp -d "$ROOT/.tmp/ios-evidence.XXXXXX")
fi
mkdir -p "$RUN/logs" "$RUN/diagnostics"
COMMIT=$(git rev-parse HEAD)
printf '%s\n' "$COMMIT" > "$RUN/commit.txt"
FAILED=()
SAMPLE="$ROOT/sdks/ios/Examples/CookieBeamSample"

# Runs xcodebuild with the full log in a file and only the result lines on the console (the raw log
# is 9,000 lines per run). Never aborts the script: the caller records the failure and carries on.
# While xcodebuild runs, a watchdog looks for a frozen sample app (iPad, runs 47207916388 and
# 47215409944: the app stopped answering mid-test and the result bundle did not say where). When the
# app's main thread spins, or the log says the app no longer goes idle, it writes the app's call
# stacks to diagnostics/hang-<name>-<n>.txt. At most three per xcodebuild call; never fails the run.
watch_for_hangs() {
  local name=$1 taken=0 last='' high=0 seen=0 pid cpu now
  while (( taken < 3 )); do
    sleep 10
    pid=$(pgrep -f 'CookieBeamSample\.app/CookieBeamSample' | head -1 || true) # by path: the name is too long for -x
    [[ -n "$pid" ]] || { last=''; high=0; continue; }
    cpu=$(ps -o %cpu= -p "$pid" 2>/dev/null | tr -d ' ' || true)
    if [[ "$pid" == "$last" && "${cpu%%.*}" -ge 80 ]] 2>/dev/null; then high=$((high + 1)); else high=0; fi
    last=$pid
    now=$(grep -c 'idle notification not received' "$RUN/logs/$name.log" 2>/dev/null || true)
    if (( high >= 2 || ${now:-0} > seen )); then
      taken=$((taken + 1)); seen=${now:-0}; high=0
      sample "$pid" 5 -file "$RUN/diagnostics/hang-$name-$taken.txt" >/dev/null 2>&1 || true
      echo "== $name: the sample app looks frozen (cpu ${cpu:-?}%); call stacks in diagnostics/hang-$name-$taken.txt"
    fi
  done
}
run_xcodebuild() {
  local name=$1 status=0 watchdog; shift
  echo "== $name"
  watch_for_hangs "$name" & watchdog=$!
  xcodebuild "$@" > "$RUN/logs/$name.log" 2>&1 || status=$?
  kill "$watchdog" 2>/dev/null || true; wait "$watchdog" 2>/dev/null || true
  grep -E "^Test Case .*(passed|failed)|[^ ]+: error: |^\*\* [A-Z ]+ \*\*|^ACCESSIBILITY AUDIT" "$RUN/logs/$name.log" | cut -c1-2000 || true
  echo "== $name: exit $status (full log: logs/$name.log)"
  return "$status"
}
# A hung test (iPad, run 47207916388) is ended by Xcode with a spindump in the result bundle instead
# of holding the runner. The longest test (large-text accessibility walk) takes about 3 minutes.
TEST_LIMITS=(-parallel-testing-enabled NO -maximum-concurrent-test-simulator-destinations 1
  -test-timeouts-enabled YES -default-test-execution-time-allowance 420 -maximum-test-execution-time-allowance 600)
# The sample app is signed to run locally (ad hoc, no team): an unsigned simulator app has no
# application identifier, so its Keychain reads fail, the TCF journal reads as unreadable and
# every layer stays closed (hosted runs 47176515366 and 47181673513).
# xcodebuild hands TEST_RUNNER_<NAME> to the test runner as <NAME>.
if [[ "$SOURCE" == live ]]; then export TEST_RUNNER_COOKIEBEAM_TCF_SUBMISSION=0; else export TEST_RUNNER_COOKIEBEAM_TCF_SUBMISSION=1; fi
SAMPLE_SIGNING=(CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=)

# Live source: what this machine's network sees of the config request, written next to the results.
# Runs 47332671142 and 47334644562 passed the preflight and then the app's first request timed out
# (10 s) minutes later, with nothing to tell the server's side from the runner's.
net_probe() {
  [[ "$SOURCE" == live ]] || return 0
  local label=$1 family
  {
    date -u '+%Y-%m-%dT%H:%M:%SZ'
    for family in -4 -6 ''; do
      curl -sS -o /dev/null -m 15 $family -H 'Accept: application/json' -H 'Accept-Language: en' \
        -w "${family:-any} http=%{http_code} v=%{http_version} ip=%{remote_ip} dns=%{time_namelookup} connect=%{time_connect} tls=%{time_appconnect} total=%{time_total}\n" \
        "$BASE_URL/api/v1/mobile/config?bannerId=$VALIDATION_BANNER&env=production&lang=en" 2>&1 || true
    done
  } > "$RUN/diagnostics/network-$label.txt" 2>&1 || true
  echo "== network $label"; cat "$RUN/diagnostics/network-$label.txt"
}
POLICY_READY=0
POLICY_ONLY=()
if has_stage policy; then
  ( cd "$SAMPLE" && xcodegen generate ) > "$RUN/logs/xcodegen.log" 2>&1 || FAILED+=('xcodegen (logs/xcodegen.log)')
fi
if [[ -n "$ONLY" ]]; then
  # One named test: it is its own smoke.
  POLICY_READY=1; POLICY_ONLY=("-only-testing:$ONLY")
  net_probe before-policy
elif has_stage policy; then
  # Smoke: build the sample and run one policy test. If the build fails, or the first layer does not
  # open (signing, Keychain, bundled data, identity), all 33 tests would each wait 30 seconds for it
  # on both devices; stop that here, with the build log or the screen dump of that one test.
  net_probe before-policy-smoke
  if run_xcodebuild policy-smoke test -project "$SAMPLE/CookieBeamSample.xcodeproj" \
      -scheme CookieBeamSample -destination "$CB_IOS_PHONE_DESTINATION" "${TEST_LIMITS[@]}" \
      -only-testing:CookieBeamTcfPolicyTests/NwP01InitialCoverageTests \
      -resultBundlePath "$RUN/policy-smoke.xcresult" -derivedDataPath "$RUN/DerivedData-policy" "${SAMPLE_SIGNING[@]}"; then
    POLICY_READY=1
  else
    net_probe after-failed-policy-smoke
    FAILED+=('policy smoke: the sample did not build, or its first layer did not open on the iPhone; the other policy tests were not run (logs/policy-smoke.log)')
  fi
fi

for PLATFORM in $DEVICES; do
  if [[ "$PLATFORM" == ios-phone ]]; then DESTINATION=$CB_IOS_PHONE_DESTINATION; else DESTINATION=$CB_IOS_IPAD_DESTINATION; fi
  if has_stage technical; then
    # Prebid is iOS-only: macOS swift test alone cannot run the consumer gate. The package's test
    # bundles are unsigned and have no Keychain; their tests inject the journal (DormancyTests).
    ( cd "$ROOT/sdks/ios" && run_xcodebuild "$PLATFORM-technical" test -scheme CookieBeam-Package \
        -destination "$DESTINATION" "${TEST_LIMITS[@]}" \
        -only-testing:CookieBeamUITests -only-testing:CookieBeamPrebidTests \
        -resultBundlePath "$RUN/$PLATFORM-technical.xcresult" \
        -derivedDataPath "$RUN/DerivedData-technical" CODE_SIGNING_ALLOWED=NO ) || FAILED+=("$PLATFORM technical tests")
  fi
  if has_stage policy && (( POLICY_READY )); then
    run_xcodebuild "$PLATFORM-policy" test -project "$SAMPLE/CookieBeamSample.xcodeproj" \
      -scheme CookieBeamSample -destination "$DESTINATION" "${TEST_LIMITS[@]}" ${POLICY_ONLY[@]+"${POLICY_ONLY[@]}"} \
      -resultBundlePath "$RUN/$PLATFORM-policy.xcresult" -derivedDataPath "$RUN/DerivedData-policy" "${SAMPLE_SIGNING[@]}" \
      || FAILED+=("$PLATFORM policy tests")
  fi
  # The exporter reports every problem it finds, not the first, and needs both result bundles.
  if [[ -d "$RUN/$PLATFORM-technical.xcresult" && -d "$RUN/$PLATFORM-policy.xcresult" ]]; then
    python3 "$ROOT/sdks/ios/Examples/Validation/export-evidence.py" \
      --technical "$RUN/$PLATFORM-technical.xcresult" --policy "$RUN/$PLATFORM-policy.xcresult" \
      --platform "$PLATFORM" --commit "$COMMIT" --output "$RUN/$PLATFORM" \
      > "$RUN/logs/$PLATFORM-export.log" 2>&1 || FAILED+=("$PLATFORM evidence export (logs/$PLATFORM-export.log)")
    cat "$RUN/logs/$PLATFORM-export.log"
  fi
done

# Diagnostics for every result bundle, passed or failed. Never fails the run by itself.
python3 "$ROOT/sdks/ios/Examples/Validation/report-results.py" --run "$RUN" --output "$RUN/diagnostics" \
  ${GITHUB_STEP_SUMMARY:+--summary "$GITHUB_STEP_SUMMARY"} || echo 'report-results.py failed; read the logs and result bundles directly.' >&2

[[ "$(git rev-parse HEAD)" == "$COMMIT" ]] || FAILED+=('the commit changed during the evidence run')
if (( ${#FAILED[@]} )); then
  printf '\nEvidence run failed. Nothing was promoted.\n' >&2
  printf '  - %s\n' "${FAILED[@]}" >&2
  printf 'Diagnostics: %s/diagnostics (summary.md, screenshots), logs: %s/logs\n' "$RUN" "$RUN" >&2
  exit 1
fi
if ! has_stage technical || ! has_stage policy || [[ -n "$ONLY" || "$DEVICES" != 'ios-phone ipados' || "$SOURCE" != live ]]; then
  printf 'Stages "%s" on "%s"%s (source %s) passed. Evidence is promoted only by a run of everything; results are in %s\n' "$STAGES" "$DEVICES" "${ONLY:+ ($ONLY)}" "$SOURCE" "$RUN"
  exit 0
fi
mkdir -p "$EVIDENCE_ROOT"
for PLATFORM in ios-phone ipados; do mv "$RUN/$PLATFORM" "$EVIDENCE_ROOT/$PLATFORM"; done
# Keep xcresults and derived data for diagnosis. No destructive cleanup.
printf 'Evidence validated at %s\nSource xcresults retained at %s\n' "$EVIDENCE_ROOT" "$RUN"
