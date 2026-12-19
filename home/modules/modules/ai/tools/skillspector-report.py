"""Render only trusted verdict vocabulary, never scanner prose or source excerpts."""

import json
import sys
from pathlib import Path

SEVERITIES = {"LOW", "MEDIUM", "HIGH", "CRITICAL"}
RECOMMENDATIONS = {"SAFE", "CAUTION", "DO_NOT_INSTALL"}


def verdict(entry):
    risk = entry.get("risk_assessment", {})
    rec = entry.get("risk_recommendation", risk.get("recommendation"))
    if not isinstance(rec, str) or not rec:
        raise ValueError("missing recommendation")
    severity = entry.get("risk_severity", risk.get("severity"))
    return (
        severity if severity in SEVERITIES else "UNKNOWN",
        rec if rec in RECOMMENDATIONS else "UNKNOWN",
    )


def visible(recommendation, threshold):
    return recommendation in {"UNKNOWN", "DO_NOT_INSTALL"} or (
        recommendation == "CAUTION" and threshold == "CAUTION"
    )


def summarize(report, root, block, threshold):
    severity, aggregate = verdict(report)
    lines = set()
    completeness = report.get("analysis_completeness", {})
    coverage = completeness.get("is_complete") is False
    # coverage_percent counts only *fully* inspected files. A single partially
    # inspected document can therefore be 0% and still have a valid verdict.
    failed = (
        report.get("execution_successful") is False
        or completeness.get("entirely_uninspected_files", 0) > 0
    )
    multi = report.get("multi_skill") is True
    children = report["skills"] if multi else [report]
    if not isinstance(children, list):
        raise ValueError("invalid skills")
    for child in children:
        if child.get("omitted"):
            coverage = True
            continue
        path = child.get("path") if multi else None
        label = json.dumps(f"{root}/{path}" if isinstance(path, str) and path else root)
        if "error" in child or child.get("execution_successful") is False:
            failed = True
            lines.add(f"SkillSpector: {label} scan failed")
            continue
        level, rec = verdict(child)
        if visible(rec, threshold):
            lines.add(f"SkillSpector: {label} [{level}] {rec}")
    if coverage:
        lines.add(f"SkillSpector: incomplete inspection of {json.dumps(root)}")
    if (
        not lines
        and visible(aggregate, threshold)
        and not (coverage and aggregate == "CAUTION")
    ):
        lines.add(
            f"SkillSpector: {json.dumps(root)} (unattributed) [{severity}] {aggregate}"
        )
    for line in sorted(lines):
        print(line, file=sys.stderr)
    if failed:
        return 1
    if block and aggregate not in {"SAFE", "CAUTION"}:
        print(
            f"SkillSpector: blocked build for {json.dumps(root)} ({aggregate})",
            file=sys.stderr,
        )
        return 1
    return 0


if __name__ == "__main__":
    filename, root, policy, debug, threshold = sys.argv[1:]
    try:
        path = Path(filename)
        diagnostics = path.with_name("stderr")
        if debug == "1" and diagnostics.is_file():
            with diagnostics.open("rb") as log:
                log.seek(max(0, diagnostics.stat().st_size - 4096))
                tail = log.read().decode(errors="replace")
            if tail:
                print("SkillSpector stderr (tail):", json.dumps(tail), file=sys.stderr)
        report = json.loads(path.read_bytes())
        if debug == "1":
            print(json.dumps(report, sort_keys=True), file=sys.stderr)
        sys.exit(summarize(report, root, policy == "1", threshold))
    except (OSError, ValueError, KeyError, AttributeError, TypeError):
        sys.exit(
            f"SkillSpector: {json.dumps(root)} missing or malformed JSON report; build blocked"
        )
