{
  lib,
  pkgs,
}: {
  enable = true;
  name = "nixf-tidy";
  description = "Run nixf-tidy (libnixf) diagnostics on Nix files";
  files = "\\.nix$";
  types = ["file"];
  entry = toString (
    pkgs.writers.writePython3 "nixf-tidy-check" {
      flakeIgnore = ["E501" "W503"];
    } ''
      import json
      import subprocess
      import sys

      nixf_tidy = "${lib.getExe pkgs.nixf}"


      def format_message(template, args):
          msg = template
          for arg in args:
              msg = msg.replace("{}", str(arg), 1)
          return msg


      failed = False
      for path in sys.argv[1:]:
          try:
              with open(path, "rb") as fh:
                  proc = subprocess.run(
                      [nixf_tidy, "--variable-lookup"],
                      stdin=fh,
                      stdout=subprocess.PIPE,
                      stderr=subprocess.PIPE,
                  )
          except OSError as exc:
              print(f"{path}: failed to read file: {exc}", file=sys.stderr)
              failed = True
              continue

          if proc.returncode != 0:
              stderr = proc.stderr.decode("utf-8", errors="replace").strip()
              print(
                  f"{path}: nixf-tidy failed (exit {proc.returncode}): {stderr}",
                  file=sys.stderr,
              )
              failed = True
              continue

          try:
              diagnostics = json.loads(proc.stdout)
          except json.JSONDecodeError as exc:
              print(f"{path}: failed to parse nixf-tidy JSON: {exc}", file=sys.stderr)
              failed = True
              continue

          for diag in diagnostics:
              lcur = diag.get("range", {}).get("lCur", {})
              line = lcur.get("line", 0) + 1
              col = lcur.get("column", 0) + 1
              sname = diag.get("sname", "unknown")
              msg = format_message(diag.get("message", ""), diag.get("args", []))
              print(f"{path}:{line}:{col}: [{sname}] {msg}", file=sys.stderr)
              failed = True

      sys.exit(1 if failed else 0)
    ''
  );
}
