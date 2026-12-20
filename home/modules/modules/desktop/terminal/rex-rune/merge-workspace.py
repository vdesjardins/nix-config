import fcntl
import json
import sys
import tempfile
from pathlib import Path
from stat import S_IMODE

path = Path(sys.argv[1]).resolve()
enabled = sys.argv[2] == "true"
appearance = json.loads(sys.argv[3])
key = "focus_follows_mouse"
has_overrides = enabled or any(value is not None for value in appearance.values())

if not has_overrides and not path.parent.exists():
    sys.exit(0)

path.parent.mkdir(parents=True, exist_ok=True)
# Rune holds this same persistent lock across its read, merge, and rename.
with path.with_name(path.name + ".lock").open("a") as lock:
    fcntl.flock(lock, fcntl.LOCK_EX)
    try:
        mode = S_IMODE(path.stat().st_mode)
        workspace = json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        if not has_overrides:
            sys.exit(0)
        mode = 0o600
        workspace = {}

    interface = workspace.get("interface", {})
    if not isinstance(interface, dict):
        raise ValueError("Rune workspace interface must be a JSON object")

    changed = False
    if enabled and interface.get(key) is not True:
        workspace.setdefault("interface", interface)[key] = True
        changed = True
    elif not enabled and key in interface:
        del interface[key]
        changed = True

    for name, value in appearance.items():
        if value is None and name in workspace:
            del workspace[name]
            changed = True
        elif value is not None and workspace.get(name) != value:
            workspace[name] = value
            changed = True
    if not changed:
        sys.exit(0)

    with tempfile.NamedTemporaryFile(
        mode="w", encoding="utf-8", dir=path.parent, delete=False
    ) as temporary:
        temp_path = Path(temporary.name)
        try:
            json.dump(workspace, temporary, indent=2, ensure_ascii=False)
            temporary.write("\n")
            temporary.close()
            temp_path.chmod(mode)
            temp_path.replace(path)
        finally:
            temp_path.unlink(missing_ok=True)
