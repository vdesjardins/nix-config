# SkillSpector Patching Guide

Home Manager runs NVIDIA SkillSpector on every installed skill at Nix build
time (`home/modules/modules/ai/tools/skillspector.nix`), and `prek` runs
`skillspector-local-skills` on modified local skills in the repository.

Skills with a `DO_NOT_INSTALL` verdict fail the build. Upstream skills fetched
via `fetchFromGitHub` are hardened with targeted `postPatch` substitutions in
their `packages/<name>/package.nix` rather than vendoring full copies.

## Updating an Upstream Skill

1. Update the package pin with `./infra.nu nix-update` (or edit `rev`/`hash`
   in `packages/<name>/package.nix`).

2. Build the Home Manager configuration:

   ```bash
   nix develop -c make hm/generate
   ```

3. Nix automatically rebuilds only the updated package and its cached
   `skillspector-<name>` derivation:
   - If upstream changed text matched by `--replace-fail`, `patchPhase` fails
     immediately so stale patches are caught.
   - If upstream introduced a new `DO_NOT_INSTALL` finding, the
     `skillspector-<name>` build fails with the skill verdict.

## Inspecting Findings

Run SkillSpector directly against the built package (or local directory) to
inspect the exact `issues` and `analysis_completeness.ledger_exceptions`:

Keep `env -u PYTHONPATH`: the dev shell's `PYTHONPATH` stops most analyzers from
loading, and the scan still exits 0 with a `CAUTION` verdict.

```bash
nix develop -c bash -c '
  out="$(nix build .#<package> --no-link --print-out-paths)"
  tmp="$(mktemp -d)"
  trap "chmod -R u+w \"$tmp\" 2>/dev/null || true; rm -rf -- \"$tmp\"" EXIT
  cp -rL "$out/skills/<skill-name>" "$tmp/skill"
  chmod -R u+w "$tmp/skill"
  env -u PYTHONPATH skillspector scan "$tmp/skill" --no-llm --format json \
    --output "$tmp/report.json" || true
  python3 - "$tmp/report.json" << "PY"
import json, sys
r = json.load(open(sys.argv[1]))
print("verdict:", r.get("risk_assessment"))
for e in r.get("analysis_completeness", {}).get("ledger_exceptions", []):
    if e.get("reason_code") != "reference_missing":
        print("exception:", e.get("reason_code"), e.get("path"), e.get("parser_diagnostic"))
for i in r.get("issues", []):
    if i.get("severity") in ("HIGH", "CRITICAL"):
        print("HIGH:", i.get("category"), i.get("location"), repr(i.get("finding")))
PY
'
```

## Triage: Real Risk vs. Static False Positive

Before patching a finding, verify whether it is a genuine risk or a static
pattern false positive:

- **Real risks** (e.g., exfiltrating environment variables, unvalidated shell
  execution, prompt injection, reading sensitive files): fix the underlying
  code or drop/disable the skill. Do not merely reword a genuinely unsafe
  operation.
- **Common static false positives** in upstream markdown/examples:
  - `analysis-evasion` caused by `static_parse_limit`: usually triggered by
    JS/TS template literals (`${...}`) or nested backticks in referenced files.
    Rewrite the example with string concatenation or plain text.
  - `Agent Snooping`: example commands referencing `~/.claude/`. Replace with
    a generic placeholder such as `path/to/skills/` or `<skills-dir>/`.
  - `Rogue Agent`: literal phrases like `Write skill` / `Edit skill` in
    skill-authoring docs. Rephrase to `Author skill` / `Revise skill`.
  - `Data Exfiltration` on `os.environ.items()` in Python wrappers: replace
    with `env = os.environ.copy(); env.pop("VAR", None)`.

## Applying and Verifying the Patch

1. Add minimal `--replace-fail` substitutions in `postPatch` inside
   `packages/<name>/package.nix`.
2. Re-run `nix develop -c make hm/generate` to confirm the `skillspector-<name>`
   derivation builds cleanly.
3. Run `nix develop -c prek run -a` before committing.
