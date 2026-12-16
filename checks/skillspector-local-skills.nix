{
  lib,
  pkgs,
  skillspector,
}: {
  enable = true;
  name = "skillspector-local-skills";
  description = "Run SkillSpector on modified local skills in the repository";
  files = "(^|/)(SKILL\\.md|(files|references|scripts|agents|assets)/)";
  entry = toString (
    pkgs.writers.writePython3 "skillspector-local-skills" {
      flakeIgnore = ["E501" "W503"];
    } ''
      import json
      import os
      from pathlib import Path
      import shutil
      import subprocess
      import sys
      import tempfile

      scanner = "${lib.getExe skillspector}"
      repo_root = Path.cwd().resolve()
      skill_roots = set()
      for raw in sys.argv[1:]:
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
          with tempfile.TemporaryDirectory() as tmp:
              scan_dir = Path(tmp) / "skill"
              shutil.copytree(
                  root,
                  scan_dir,
                  ignore=shutil.ignore_patterns("default.nix", "package.nix", "tests"),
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
              sev = (
                  report.get("risk_severity")
                  or risk.get("severity")
                  or "UNKNOWN"
              )
              if rec not in {"SAFE", "CAUTION"} or proc.returncode != 0:
                  print(
                      f"SkillSpector: {root} [{sev}] {rec}",
                      file=sys.stderr,
                  )
                  failed = True
      sys.exit(1 if failed else 0)
    ''
  );
}
