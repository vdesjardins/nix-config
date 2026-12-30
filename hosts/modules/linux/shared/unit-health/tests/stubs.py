"""Fake `systemctl`, `ss` and `passage`, driven by the files in $STUB_STATE."""

import os
import pathlib
import sys

name = os.path.basename(sys.argv[0])
args = sys.argv[1:]
state = pathlib.Path(os.environ["STUB_STATE"])


def flag(path):
    return (state / path).exists()


if name == "passage":
    sys.exit(1 if flag(f"unreadable/{args[-1].replace('/', '_')}") else 0)
if name == "ss":
    print(
        f"LISTEN 0 128 *:{os.environ['CONNECT_PORT']} *:* "
        'users:(("spotifyd",pid=42,fd=9))'
    )
    sys.exit(0)

user = "--user" in args
if "list-units" in args:
    if user and flag("failed"):
        print((state / "failed").read_text().strip(), "loaded failed failed x")
    sys.exit(0)
units = [a for a in args[args.index("show") + 1 :] if not a.startswith("-")]
if units == ["*.service"]:
    units = ["flappy.service"] if user else []
blocks = []
for unit in units:
    active = "inactive" if flag(f"stopped/{unit}") else "active"
    restarts = (state / "restarts").read_text().strip() if flag("restarts") else "0"
    blocks.append(
        f"Id={unit}\nActiveState={active}\nMainPID=42\nNRestarts={restarts}\n"
        f"LastTriggerUSec=@{int(__import__('time').time())}"
    )
print("\n\n".join(blocks))
