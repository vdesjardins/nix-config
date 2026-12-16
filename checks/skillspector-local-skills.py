import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Run SkillSpector on modified local skills in the repository."
    )
    parser.add_argument("--scanner", required=True, help="Path to skillspector binary")
    parser.add_argument(
        "--excluded",
        required=True,
        help="JSON list of excluded file/directory names shared with mkSkillSource",
    )
    parser.add_argument("files", nargs="*", help="Modified file paths from pre-commit")
    args = parser.parse_args()

    scanner = args.scanner
    excluded_names = json.loads(args.excluded)
    repo_root = Path.cwd().resolve()

    skill_roots: set[Path] = set()
    for raw in args.files:
        p = Path(raw).resolve()
        cur = p if p.is_dir() else p.parent
        while cur != cur.parent:
            if (cur / "SKILL.md").is_file():
                skill_roots.add(cur)
                break
            if cur == repo_root:
                break
            cur = cur.parent

    env = os.environ.copy()
    env.pop("PYTHONPATH", None)

    failed = False
    for root in sorted(skill_roots):
        default_nix = root / "default.nix"
        filters_non_skill = True
        if default_nix.is_file():
            nix_text = default_nix.read_text()
            uses_local_dir = bool(re.search(r"\bpath\s*=\s*\./\.", nix_text))
            uses_shared_helper = bool(re.search(r"\bmkSkillSource\b", nix_text))
            if uses_local_dir and not uses_shared_helper:
                filters_non_skill = False
                print(
                    f"SkillSpector: {default_nix} bundles `./.` without `mkSkillSource` "
                    "(from lib/skill-source.nix); use `mkSkillSource` so install and "
                    "pre-commit apply the same exclusions",
                    file=sys.stderr,
                )
                failed = True

        with tempfile.TemporaryDirectory() as tmp:
            scan_dir = Path(tmp) / "skill"
            ignore = (
                shutil.ignore_patterns(*excluded_names) if filters_non_skill else None
            )
            shutil.copytree(
                root,
                scan_dir,
                ignore=ignore,
            )
            report_path = Path(tmp) / "report.json"
            proc = subprocess.run(
                [
                    scanner,
                    "scan",
                    str(scan_dir),
                    "--no-llm",
                    "--format",
                    "json",
                    "--output",
                    str(report_path),
                ],
                env=env,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.PIPE,
                text=True,
            )
            if not report_path.is_file():
                print(
                    f"SkillSpector: {root} failed (exit {proc.returncode})",
                    file=sys.stderr,
                )
                failed = True
                continue
            report = json.loads(report_path.read_text())
            risk = report.get("risk_assessment", {})
            rec = (
                report.get("risk_recommendation")
                or risk.get("recommendation")
                or "UNKNOWN"
            )
            sev = report.get("risk_severity") or risk.get("severity") or "UNKNOWN"
            if rec not in {"SAFE", "CAUTION"} or proc.returncode != 0:
                print(
                    f"SkillSpector: {root} [{sev}] {rec}",
                    file=sys.stderr,
                )
                failed = True

    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
