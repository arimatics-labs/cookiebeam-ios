#!/usr/bin/env python3
"""Diagnostics for an evidence run: what every test did, and every screenshot, in one folder.

scripts/evidence.sh runs this after all stages, passed or failed, so a single hosted Mac run shows
every problem at once. For each `*.xcresult` in the run folder it writes

- `<bundle>-tests.json`: the raw `xcresulttool get test-results tests` document,
- `<bundle>-attachments/`: the screenshot and text attachments (the tests' own screenshots and the
  ones XCTest takes automatically when a test fails, plus spindumps of tests that hit the time
  allowance); XCTest's per-step binary snapshots are dropped, they stay in the result bundle,
- `failures/`: the attachments of failed tests again, named after their test,

and one `summary.md` (also appended to the GitHub step summary) with the result of every bundle,
each failed test with its failure messages, and the accessibility audit lines from the logs.

It never decides pass or fail and always exits 0: the gate is xcodebuild and export-evidence.py.
A bundle it cannot read is reported in the summary, with the raw error, and the others still run.
"""
import argparse
import json
import re
import shutil
import subprocess
from pathlib import Path


def walk(node, suites=()):
    """Yield (test case node, enclosing suite names) for every test case under `node`."""
    if isinstance(node, list):
        for child in node:
            yield from walk(child, suites)
    elif isinstance(node, dict):
        if node.get("nodeType") == "Test Case":
            yield node, suites
        else:
            name = node.get("name")
            inner = suites + ((name,) if name and node.get("nodeType") in ("Test Suite", "Unit test bundle", "UI test bundle") else ())
            yield from walk(node.get("children", []), inner)


def messages(node):
    """Failure and other message texts below a test case (repetitions and activities included)."""
    found = []
    if isinstance(node, list):
        for child in node:
            found += messages(child)
    elif isinstance(node, dict):
        if node.get("nodeType") in ("Failure Message", "Runtime Warning") and node.get("name"):
            found.append(node["name"])
        found += messages(node.get("children", []))
    return found


def summarize(document):
    """[(identifier, result, duration, [messages])] for every test case of a tests document."""
    rows = []
    for test, _suites in walk(document.get("testNodes", [])):
        rows.append((test.get("nodeIdentifier") or test.get("name") or "?", test.get("result") or "no result",
                     test.get("duration") or "", messages(test.get("children", []))))
    return rows


KEPT_ATTACHMENTS = {".png", ".jpg", ".jpeg", ".heic", ".txt"}


def safe(name):
    return re.sub(r"[^A-Za-z0-9._-]+", "_", name).strip("_")[:120] or "unnamed"


def export_attachments(bundle, folder, failed, failures):
    subprocess.run(["xcrun", "xcresulttool", "export", "attachments", "--path", str(bundle),
                    "--output-path", str(folder)], check=True, capture_output=True, text=True)
    manifest = json.loads((folder / "manifest.json").read_text())
    # Keep screenshots and text only. XCTest also attaches a "UI Snapshot" and a "Synthesized Event"
    # (binary plists) to every step; with the full vendor list those made one run's upload 1.7 GB
    # (run 47409063986) and the readable part of it was 23 MB.
    for exported in folder.iterdir():
        if exported.name != "manifest.json" and exported.suffix.lower() not in KEPT_ATTACHMENTS:
            exported.unlink()
    copied = 0
    for entry in manifest:
        identifier = entry.get("testIdentifier") or ""
        if not any(identifier == name or identifier.endswith("/" + name) or name.endswith("/" + identifier) for name in failed):
            continue
        for index, attachment in enumerate(entry.get("attachments", [])):
            exported = attachment.get("exportedFileName") or ""
            source = folder / exported
            if Path(exported).name != exported or not source.is_file():
                continue
            failures.mkdir(parents=True, exist_ok=True)
            label = safe(attachment.get("suggestedHumanReadableName") or exported)
            shutil.copyfile(source, failures / f"{safe(bundle.stem)}-{safe(identifier)}-{index}-{label}")
            copied += 1
    return len(manifest), copied


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--run", required=True, help="evidence run folder holding *.xcresult and logs/")
    parser.add_argument("--output", required=True)
    parser.add_argument("--summary", help="file to append the summary to (GITHUB_STEP_SUMMARY)")
    args = parser.parse_args()
    run, output = Path(args.run), Path(args.output)
    output.mkdir(parents=True, exist_ok=True)
    lines = ["# iOS evidence run", ""]
    commit = run / "commit.txt"
    if commit.is_file():
        lines += [f"Commit `{commit.read_text().strip()}`", ""]
    bundles = sorted(run.glob("*.xcresult"))
    if not bundles:
        lines += ["No result bundle was produced: the run stopped before any test. Read `logs/`.", ""]
    for bundle in bundles:
        lines += [f"## {bundle.stem}", ""]
        try:
            raw = subprocess.check_output(["xcrun", "xcresulttool", "get", "test-results", "tests", "--path", str(bundle)])
            (output / f"{bundle.stem}-tests.json").write_bytes(raw)
            rows = summarize(json.loads(raw))
        except (subprocess.CalledProcessError, OSError, ValueError) as error:
            lines += [f"Could not read the test results: `{error}`", ""]
            continue
        counts = {}
        for _identifier, result, _duration, _messages in rows:
            counts[result] = counts.get(result, 0) + 1
        lines += [", ".join(f"{count} {result}" for result, count in sorted(counts.items())) or "no test cases", ""]
        failed = [row for row in rows if row[1] not in ("Passed", "Skipped")]
        for identifier, result, duration, texts in failed:
            lines.append(f"- **{identifier}**: {result} {duration}".rstrip())
            lines += [f"  - {text[:3000]}" for text in texts] or ["  - (no failure message recorded)"]
        skipped = [row[0] for row in rows if row[1] == "Skipped"]
        if skipped:
            lines.append("- Skipped: " + ", ".join(skipped))
        try:
            total, copied = export_attachments(bundle, output / f"{bundle.stem}-attachments",
                                               [row[0] for row in failed], output / "failures")
            lines += ["", f"Attachments of {total} tests in `{bundle.stem}-attachments/`; {copied} of failed tests also in `failures/`.", ""]
        except (subprocess.CalledProcessError, OSError, ValueError) as error:
            detail = getattr(error, "stderr", "") or ""
            lines += ["", f"Could not export attachments: `{error}` {detail[:500]}", ""]
    audit = []
    for log in sorted((run / "logs").glob("*.log")):
        for line in log.read_text(errors="replace").splitlines():
            if "ACCESSIBILITY AUDIT" in line:
                audit.append(f"- `{log.stem}`: {line.strip()[:600]}")
    if audit:
        lines += ["## Accessibility audit findings (tolerated and failing)", "", *sorted(set(audit)), ""]
    text = "\n".join(lines) + "\n"
    (output / "summary.md").write_text(text)
    print(text)
    if args.summary:
        with open(args.summary, "a") as handle:
            handle.write(text)


if __name__ == "__main__":
    try:
        main()
    except Exception as error:  # diagnostics must never turn a readable failure into a crash
        print(f"report-results.py could not finish: {error!r}")
