#!/usr/bin/env python3
"""T152-I: compare unsigned, same-toolchain Release .app bundles on the owner Mac.

A runtime enabled=false build is NOT a pre-TCF baseline: it still includes the
engine. Use the same sample integration built at a verified pre-TCF revision.
Reports actual uncompressed bundle bytes; makes no App Store download-size claim.
"""
import argparse
import hashlib
import json
import platform
import subprocess
from pathlib import Path


def inventory(bundle):
    if not bundle.is_dir() or bundle.suffix != ".app":
        raise ValueError("Expected a built .app directory")
    files = {}
    for path in sorted(bundle.rglob("*")):
        if path.is_file() and not path.is_symlink():
            relative = path.relative_to(bundle).as_posix()
            if "_CodeSignature" in path.parts:
                raise ValueError("Use unsigned builds for reproducible comparison")
            data = path.read_bytes()
            files[relative] = dict(bytes=len(data), sha256=hashlib.sha256(data).hexdigest())
    if not files:
        raise ValueError("Empty app bundle")
    return files


def main():
    parser = argparse.ArgumentParser()
    for name in ["baseline", "tcf", "baseline-commit", "tcf-commit", "report"]:
        parser.add_argument("--" + name, required=True)
    args = parser.parse_args()
    if platform.system() != "Darwin":
        raise ValueError("Build and measure on the owner Mac")
    if args.baseline_commit == args.tcf_commit:
        raise ValueError("A runtime toggle does not remove TCF code; use a pre-TCF baseline")
    baseline = inventory(Path(args.baseline))
    enabled = inventory(Path(args.tcf))
    if any(name.endswith("cookiebeam-tcf-engine.js") for name in baseline):
        raise ValueError("Baseline already contains the TCF engine")
    if not any(name.endswith("cookiebeam-tcf-engine.js") for name in enabled):
        raise ValueError("TCF app is missing its production engine resource")
    # Keep optional bundled GVL bytes visible separately; do not silently exclude
    # bundled resources under the specification's cached-GVL exception.
    before = sum(item["bytes"] for item in baseline.values())
    after = sum(item["bytes"] for item in enabled.values())
    delta = after - before
    report = dict(baselineCommit=args.baseline_commit, tcfCommit=args.tcf_commit,
                  xcode=subprocess.check_output(["xcodebuild", "-version"], text=True).strip(),
                  configuration="Release, unsigned, arm64 device", measurement="uncompressed app bundle bytes",
                  baselineBytes=before, tcfBytes=after, deltaBytes=delta, limitBytes=300000,
                  passed=0 <= delta <= 300000, baselineFiles=baseline, tcfFiles=enabled)
    Path(args.report).write_text(json.dumps(report, indent=2) + "\n")
    if not report["passed"]:
        raise SystemExit("Size gate failed; inspect the report and verify comparable inputs")


if __name__ == "__main__":
    main()
