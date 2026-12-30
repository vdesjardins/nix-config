import json
import os
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path


def literal(value):
    # Nix double-quoted string. JSON arrays travel as data, not expressions.
    return json.dumps(value, ensure_ascii=False).replace("${", r"\${")


def candidates(files):
    root = Path("home/modules/modules")
    groups = []
    for filename in files:
        path = Path(filename)
        if not path.is_relative_to(root):
            return None  # shared file: full sweep
        relative = path.relative_to(root)
        if "tests" in relative.parts:
            continue
        group = []
        for candidate in (relative, *relative.parents):
            if (root / candidate / "default.nix").is_file() or (
                candidate == relative and candidate.suffix == ".nix"
            ):
                group.append("isolated-" + "-".join(candidate.with_suffix("").parts))
        if group:
            groups.append(group)
    return groups


def evaluate(system, groups):
    selected = (
        "results"
        if groups is None
        else f"""builtins.listToAttrs (builtins.concatMap (group: let
      matches = builtins.filter (key: builtins.hasAttr key results) group;
    in if matches == [] then [] else let key = builtins.head matches;
    in [{{name = key; value = results.${{key}};}}]) (builtins.fromJSON {literal(json.dumps(groups))}))"""
    )
    expr = f"""get: let results = get {literal(system)}; in builtins.mapAttrs (_: r: let
      attempt = builtins.tryEval (builtins.deepSeq r.violations r.violations);
    in if attempt.success then attempt.value else [{{rule = "EVAL_ERROR"; message = "unexpected evaluation failure";}}]) ({selected})"""
    proc = subprocess.run(
        [
            "nix",
            "eval",
            "--no-write-lock-file",
            "--json",
            ".#lib.isolationResults",
            "--apply",
            expr,
        ],
        stdout=subprocess.PIPE,
    )
    if proc.returncode:
        # tryEval cannot catch every Nix error. Diagnose all other names even
        # if one module fails with an uncatchable error.
        if groups and len(groups) > 1:
            mid = len(groups) // 2
            left = evaluate(system, groups[:mid])
            right = evaluate(system, groups[mid:])
            return left or right
        return 1
    violations = json.loads(proc.stdout)
    failed = False
    for key, errors in violations.items():
        if errors:
            failed = True
            print(f"{key}: {json.dumps(errors)}", file=sys.stderr)
    print(f"Checked {len(violations)} isolated modules on {system}.")
    return int(failed)


def main(system, files):
    # A build sandbox has no nix to evaluate with; the isolated-* flake checks
    # cover the same sweep there.
    if "NIX_BUILD_TOP" in os.environ and shutil.which("nix") is None:
        print("Skipped: nix is unavailable inside a build sandbox.")
        return 0
    groups = candidates(files)
    if groups == []:
        return 0
    size = int(os.environ.get("ISOLATION_BATCH_SIZE", "8"))
    workers = int(os.environ.get("ISOLATION_WORKERS", "2"))
    if size < 1 or workers < 1:
        raise ValueError("batch size and workers must be positive")
    if groups is not None and len(groups) <= size:
        return evaluate(system, groups)

    # Discover once, without forcing results. Keep identical baselines adjacent.
    manifest = json.loads(
        subprocess.check_output(
            [
                "nix",
                "eval",
                "--no-write-lock-file",
                "--json",
                ".#lib.isolationGroups",
                "--apply",
                f"get: get {literal(system)}",
            ]
        )
    )
    ordered = [key for family in manifest for key in family]
    if groups is not None:
        available = set(ordered)
        selected = {
            next((k for k in group if k in available), None) for group in groups
        }
        ordered = [k for k in ordered if k in selected]
    batches = [
        [[k] for k in ordered[i : i + size]] for i in range(0, len(ordered), size)
    ]
    print(
        f"Checking {len(ordered)} isolated modules in {len(batches)} batches.",
        flush=True,
    )
    with ThreadPoolExecutor(max_workers=workers) as pool:
        codes = list(pool.map(lambda batch: evaluate(system, batch), batches))
    return int(any(codes))


if __name__ == "__main__":
    sys.exit(main(sys.argv[1], sys.argv[2:]))
