#!/usr/bin/env bash
# Linux check of the Swift that only a Mac can build (run by the `linux` job of ios-sdk.yml, and by
# hand before any hosted Mac run: Validation/GATES.md, "Hosted Mac runs").
#
# 1. Parses every Swift file of the SDK, its tests and the sample app, including the SwiftUI and
#    XCUITest sources that Package.swift leaves out on Linux. Catches syntax errors.
# 2. Type-checks the policy UI tests (Tests/CookieBeamUITests/Tcf/Policy) against a stand-in for the
#    XCUITest API (scripts/linux/XCUITestApiStub.swift). Catches typos, missing helpers and wrong
#    arguments. It cannot prove the tests pass: only a simulator can.
#
# Needs a Swift toolchain (SWIFTC, default `swiftc`). No Xcode, no SDK.
set -euo pipefail
cd "$(dirname "$0")/.."
SWIFTC=${SWIFTC:-swiftc}
find Sources Tests Examples -name '*.swift' -print0 | xargs -0 "$SWIFTC" -frontend -parse
echo "Parsed $(find Sources Tests Examples -name '*.swift' | wc -l | tr -d ' ') Swift files."
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
COUNT=0
for FILE in Tests/CookieBeamUITests/Tcf/Policy/*.swift; do
  # The tests are compiled only for iOS; here the platform condition is dropped so they are checked.
  grep -q '^#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)$' "$FILE" || { echo "$FILE: expected '#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)' as its guard" >&2; exit 1; }
  # `@MainActor` is dropped too: Apple's XCTestCase runs its overrides on the main actor, the
  # open-source one on Linux does not, and the difference only produces isolation noise here.
  sed -e 's/^#if COOKIEBEAM_TCF_EVIDENCE && os(iOS)$/#if COOKIEBEAM_TCF_EVIDENCE/' -e '/^@MainActor$/d' "$FILE" > "$WORK/$(basename "$FILE")"
  COUNT=$((COUNT + 1))
done
"$SWIFTC" -typecheck -swift-version 5 -D COOKIEBEAM_TCF_EVIDENCE -module-name CookieBeamTcfPolicyTests \
  scripts/linux/XCUITestApiStub.swift "$WORK"/*.swift
echo "Type-checked $COUNT policy test files against the XCUITest stand-in."
