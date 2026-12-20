"""Merge Nix-owned zaly settings without making runtime config read-only."""

import json
import os
import sys
import tempfile
from collections.abc import MutableMapping
from pathlib import Path


def reconcile(current, previous, desired):
    """Remove stale owned keys, preserve unmanaged keys, and apply Nix values."""
    for key, old in previous.items():
        if key not in desired:
            if isinstance(old, dict) and isinstance(current.get(key), MutableMapping):
                reconcile(current[key], old, {})
                if not current[key]:
                    current.pop(key, None)
            else:
                current.pop(key, None)
    for key, value in desired.items():
        if isinstance(value, dict):
            if key not in current or not isinstance(current[key], MutableMapping):
                current[key] = {}
            old = previous.get(key, {})
            reconcile(current[key], old if isinstance(old, dict) else {}, value)
        else:
            current[key] = value


def atomic_write(path, content):
    """Replace the directory entry, never follow a Nix-store symlink on write."""
    descriptor, temporary = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    try:
        with os.fdopen(descriptor, "w") as output:
            output.write(content)
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def merge(source, destination, manifest):
    desired = json.loads(source.read_text())
    if not desired and not manifest.exists():
        return
    current = json.loads(destination.read_text()) if destination.exists() else {}
    previous = json.loads(manifest.read_text()) if manifest.exists() else {}
    reconcile(current, previous, desired)
    destination.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    atomic_write(destination, json.dumps(current, indent=2) + "\n")
    atomic_write(manifest, json.dumps(desired, indent=2) + "\n")


if __name__ == "__main__":
    merge(*(Path(argument) for argument in sys.argv[1:]))
