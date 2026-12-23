#!/usr/bin/env python3
"""Export only passed XCUITest attachments, tied to the test and source commit.

Requires Xcode 16+ xcresulttool test-results/attachments commands. An unknown
schema, missing test, skipped test, failed test, duplicate image or invalid PNG
is a gate failure. No placeholder image or hand-authored pass record is accepted.

The one exception is a named pending skip (`--pending-skip 'Class/test()=reason'`), which
scripts/evidence.sh passes only while a fixture tracked by an open issue is absent (#2293).
Such a test must actually report Skipped, and it is recorded as pending in the manifest and
the technical answers, never as passed.

Every problem is collected and printed together (one hosted Mac run must show all of them), then
the exporter exits 1. Whatever was exported stays in the output folder for diagnosis; evidence.sh
promotes that folder only after a clean exit.
"""
import argparse
import hashlib
import json
import re
import shutil
import subprocess
from pathlib import Path


def matches(identifier, pending):
    return identifier == pending or identifier.endswith("/" + pending)


def collect_tests(document):
    tests = []

    def visit(node):
        if isinstance(node, list):
            for child in node:
                visit(child)
        elif isinstance(node, dict):
            if node.get("nodeType") == "Test Case":
                tests.append(node)
            else:
                visit(node.get("children", []))
    visit(document.get("testNodes", []))
    return tests


def classify(tests, bundle, pending=None):
    """Passed tests, pending-skipped tests and every problem found, without stopping at the first."""
    pending = pending or {}
    problems = []
    if not tests:
        problems.append(f"No test cases found in {bundle}")
    passed, skipped = [], []
    for test in tests:
        result = test.get("result")
        if result == "Passed":
            passed.append(test)
        elif result == "Skipped" and any(matches(test["nodeIdentifier"], p) for p in pending):
            skipped.append(test)
        else:
            problems.append(f"{test.get('nodeIdentifier', '?')}: {result or 'no result'} in {bundle}")
    for name in pending:
        if not any(matches(test["nodeIdentifier"], name) for test in skipped):
            problems.append(f"Pending skip {name} did not report Skipped in {bundle}")
    return passed, skipped, problems


def result_tests(bundle, pending=None):
    raw = subprocess.check_output(["xcrun", "xcresulttool", "get", "test-results", "tests", "--path", str(bundle)])
    return classify(collect_tests(json.loads(raw)), bundle, pending)


def main():
    parser = argparse.ArgumentParser()
    for name in ["technical", "policy", "platform", "commit", "output"]:
        parser.add_argument("--" + name, required=True)
    parser.add_argument("--pending-skip", action="append", default=[])
    args = parser.parse_args()
    pending = {}
    for entry in args.pending_skip:
        name, separator, reason = entry.partition("=")
        if not separator or not name or "#" not in reason:
            raise ValueError("A pending skip needs 'Class/test()=reason naming its issue'")
        pending[name] = reason
    if args.platform not in {"ios-phone", "ipados"} or not re.fullmatch(r"[0-9a-f]{40}", args.commit):
        raise ValueError("Invalid evidence provenance")
    output = Path(args.output)
    output.mkdir(parents=True, exist_ok=False)
    problems = []
    technical, technical_skipped, found = result_tests(Path(args.technical), pending)
    problems += found
    policy, _, found = result_tests(Path(args.policy))
    problems += found
    technical_map = {}
    for number in range(1, 14):
        matched = [test["nodeIdentifier"] for test in technical if f"NwT{number:02}" in test["nodeIdentifier"]]
        if not matched:
            problems.append(f"Missing NW-T{number:02} passing result")
        technical_map[f"NW-T{number:02}"] = matched
    if not any("PrebidConsumerTests" in test["nodeIdentifier"] for test in technical):
        problems.append("The real iOS Prebid consumer test did not run")
    images = {}
    manifest = []
    for index, test in enumerate(policy):
        identifier = test["nodeIdentifier"]
        folder = output / "attachments" / str(index)
        folder.mkdir(parents=True)
        try:
            subprocess.run(["xcrun", "xcresulttool", "export", "attachments", "--path", args.policy,
                            "--test-id", identifier, "--output-path", str(folder)], check=True)
            entries = json.loads((folder / "manifest.json").read_text())
        except (subprocess.CalledProcessError, OSError, ValueError) as error:
            problems.append(f"Could not export attachments of {identifier}: {error}")
            continue
        for entry in entries:
            for attachment in entry["attachments"]:
                name = attachment["suggestedHumanReadableName"]
                match = re.search(r"NW-P\d{2}(?:-[a-z]+(?:-[a-z]+)*)?", name)
                if not match:
                    continue
                check = match.group()
                expected_number = re.match(r"NW-P(\d{2})", check).group(1)
                if f"NwP{expected_number}" not in identifier:
                    problems.append(f"Attachment {check} belongs to wrong acceptance test {identifier}")
                    continue
                if check in images:
                    problems.append(f"Duplicate screenshot for {check}")
                    continue
                exported = attachment["exportedFileName"]
                if Path(exported).name != exported:
                    problems.append(f"Unsafe exported attachment name for {check}")
                    continue
                source = folder / exported
                data = source.read_bytes()
                if not data.startswith(b"\x89PNG\r\n\x1a\n") or not 0 < len(data) < 10_000_000:
                    problems.append(f"Invalid PNG or size for {check}")
                    continue
                target = output / (check + ".png")
                shutil.copyfile(source, target)
                images[check] = target
                manifest.append(dict(platform=args.platform, check=check, file=target.name, bytes=len(data),
                                     test=identifier, commit=args.commit, sha256=hashlib.sha256(data).hexdigest()))
    required = {f"NW-P{number:02}" for number in range(1, 33) if number != 24} | {"NW-P14-de"}
    missing = required - images.keys()
    if missing:
        problems.append("Missing acceptance screenshots: " + ", ".join(sorted(missing)))
    if problems:
        print(f"Evidence export for {args.platform} found {len(problems)} problem(s):")
        for problem in problems:
            print("  - " + problem)
        raise SystemExit(1)
    answers = ["# Native technical answers", "", f"Commit: `{args.commit}`", "",
               "The policy harness asserts actual sample identity 4094 before each screenshot test.", ""]
    for check, tests in technical_map.items():
        answer = ("Yes: registration completed, CMP ID not yet received (production identity pending; validation identity 4094)."
                  if check == "NW-T05" else "Verified by the passing tests below; see their assertions and xcresult.")
        answers.extend([f"## {check}", "", answer, "", "Result: passed", "", *[f"- `{test}`" for test in tests], ""])
    if technical_skipped:
        answers.extend(["## Pending (skipped, not passed)", ""])
        for test in technical_skipped:
            reason = next(r for p, r in pending.items() if matches(test["nodeIdentifier"], p))
            answers.append(f"- `{test['nodeIdentifier']}`: {reason}")
            manifest.append(dict(platform=args.platform, check="pending", test=test["nodeIdentifier"],
                                 result="Skipped", reason=reason, commit=args.commit))
        answers.append("")
    (output / "technical-answers.md").write_text("\n".join(answers))
    for check, tests in technical_map.items():
        manifest.append(dict(platform=args.platform, check=check, file="technical-answers.md",
                             bytes=(output / "technical-answers.md").stat().st_size, test=tests, commit=args.commit))
    (output / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    (output / "provenance.json").write_text(json.dumps(dict(generatorVersion=1, identity=4094,
        commit=args.commit, technicalResult=args.technical, policyResult=args.policy), indent=2) + "\n")


if __name__ == "__main__":
    main()
