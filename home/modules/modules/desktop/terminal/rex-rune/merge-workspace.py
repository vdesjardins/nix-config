"""Merge Nix-managed settings into Rune's workspace.json.

argv: workspace path, manifest path, JSON {"set": {...}, "unset": [[key, ...], ...]}.
"set" is deep-merged; leaves are scalars, lists, or empty objects. "unset" names
keys that are managed but currently unset. The manifest records the leaf paths
written last time so keys dropped from Nix are removed; keys never managed stay.
"""

import fcntl
import json
import sys
import tempfile
from pathlib import Path
from stat import S_IMODE

path = Path(sys.argv[1]).resolve()
manifest_path = Path(sys.argv[2])
request = json.loads(sys.argv[3])
desired = request["set"]


def leaves(tree, prefix=()):
    for name, value in tree.items():
        if isinstance(value, dict) and value:
            yield from leaves(value, prefix + (name,))
        else:
            yield prefix + (name,)


def lookup(tree, keys):
    for name in keys:
        if not isinstance(tree, dict) or name not in tree:
            return False, None
        tree = tree[name]
    return True, tree


def delete(tree, keys):
    found, parent = lookup(tree, keys[:-1])
    if found and isinstance(parent, dict) and keys[-1] in parent:
        del parent[keys[-1]]
        return True
    return False


def merge(tree, values):
    changed = False
    for name, value in values.items():
        if isinstance(value, dict) and value:
            child = tree.get(name)
            if not isinstance(child, dict):
                child = tree[name] = {}
                changed = True
            changed |= merge(child, value)
        elif tree.get(name) != value or name not in tree:
            tree[name] = value
            changed = True
    return changed


def write_atomic(target, document, mode):
    with tempfile.NamedTemporaryFile(
        mode="w", encoding="utf-8", dir=target.parent, delete=False
    ) as temporary:
        temp_path = Path(temporary.name)
        try:
            json.dump(document, temporary, indent=2, ensure_ascii=False)
            temporary.write("\n")
            temporary.close()
            temp_path.chmod(mode)
            temp_path.replace(target)
        finally:
            temp_path.unlink(missing_ok=True)


current = {tuple(keys) for keys in leaves(desired)}
try:
    previous = {tuple(keys) for keys in json.loads(manifest_path.read_text())}
except FileNotFoundError:
    previous = set()
removals = sorted((previous | {tuple(k) for k in request["unset"]}) - current)

if not current and not removals and not path.parent.exists():
    sys.exit(0)

path.parent.mkdir(parents=True, exist_ok=True)
# Rune holds this same persistent lock across its read, merge, and rename.
with path.with_name(path.name + ".lock").open("a") as lock:
    fcntl.flock(lock, fcntl.LOCK_EX)
    try:
        mode = S_IMODE(path.stat().st_mode)
        workspace = json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        mode = 0o600
        workspace = {}
    if not isinstance(workspace, dict):
        raise ValueError("Rune workspace must be a JSON object")

    parents = {leaf[:i] for leaf in current for i in range(1, len(leaf))}
    for keys in parents:
        found, value = lookup(workspace, keys)
        if found and not isinstance(value, dict):
            raise ValueError(f"Rune workspace {'.'.join(keys)} must be a JSON object")

    changed = False
    for keys in removals:
        changed |= delete(workspace, keys)
    changed |= merge(workspace, desired)

    if changed and (current or path.exists()):
        write_atomic(path, workspace, mode)

    manifest = sorted(list(keys) for keys in current)
    if manifest:
        manifest_path.parent.mkdir(parents=True, exist_ok=True)
        if (
            not manifest_path.exists()
            or json.loads(manifest_path.read_text()) != manifest
        ):
            write_atomic(manifest_path, manifest, 0o600)
    else:
        manifest_path.unlink(missing_ok=True)
