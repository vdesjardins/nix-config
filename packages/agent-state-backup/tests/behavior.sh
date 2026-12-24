# shellcheck shell=bash
set -euo pipefail

: "${storeFile:?}" # set by the Nix check
export HOME="$PWD/home"
export RESTIC_REPOSITORY="$PWD/repository"
export RESTIC_PASSWORD_COMMAND="echo test-password"
export RESTIC_CACHE_DIR="$PWD/restic-cache"

mkdir -p "$HOME/.claude/projects/demo" "$HOME/.claude/cache" \
	"$HOME/.local/share/opencode" "$HOME/.mozilla/firefox/default" \
	"$HOME/.local/share/direnv/allow" "$HOME/unlisted"
echo conversation >"$HOME/.claude/projects/demo/session.jsonl"
echo junk >"$HOME/.claude/cache/junk"
echo secret >"$HOME/unlisted/file"
echo tabs >"$HOME/.mozilla/firefox/default/recovery.jsonlz4"
ln -s "$storeFile" "$HOME/.mozilla/firefox/default/user.js"

# One database open in WAL mode with uncheckpointed rows, and one held
# exclusively, as Firefox does.
python3 - <<'PY' &
import os, sqlite3, time
home = os.environ["HOME"]
def database(path, *pragmas):
    connection = sqlite3.connect(path, isolation_level=None)
    for pragma in pragmas:
        connection.execute("PRAGMA " + pragma)
    connection.execute("CREATE TABLE t (value TEXT)")
    connection.execute("INSERT INTO t VALUES ('kept')")
    return connection
held = [
    database(f"{home}/.local/share/opencode/opencode.db",
             "journal_mode=WAL", "wal_autocheckpoint=0"),
    database(f"{home}/.mozilla/firefox/default/places.sqlite",
             "locking_mode=EXCLUSIVE", "journal_mode=WAL", "wal_autocheckpoint=0"),
]
custom = sqlite3.connect(f"{home}/.mozilla/firefox/default/suggest.sqlite")
custom.create_collation("custom", lambda a, b: (a > b) - (a < b))
custom.execute("CREATE TABLE t (value TEXT COLLATE custom PRIMARY KEY)")
custom.execute("INSERT INTO t VALUES ('kept')")
custom.commit()
custom.close()
open("ready", "w").close()
time.sleep(600)
PY
writer=$!
trap 'kill "$writer"' EXIT
for _ in $(seq 100); do
	[ -e ready ] && break
	sleep 0.1
done

agent-state-backup

restic restore latest --target restored
for file in .claude/projects/demo/session.jsonl .mozilla/firefox/default/recovery.jsonlz4; do
	cmp "$HOME/$file" "restored/$file"
done
for database in .local/share/opencode/opencode.db .mozilla/firefox/default/places.sqlite; do
	[ "$(sqlite3 "restored/$database" 'SELECT value FROM t')" = kept ]
done
[ -e restored/.mozilla/firefox/default/suggest.sqlite ]
[ ! -e restored/.claude/cache ]
[ ! -e restored/unlisted ]
[ ! -L restored/.mozilla/firefox/default/user.js ]
[ ! -e "$HOME/.cache/agent-state-backup" ]

# An unreadable file fails the run but does not lose the rest.
echo bad >"$HOME/.claude/projects/demo/unreadable"
chmod 000 "$HOME/.claude/projects/demo/unreadable"
status=0
agent-state-backup 2>errors || status=$?
[ "$status" = 3 ]
grep -q 'not copied: .*unreadable' errors
[ "$(restic snapshots --json | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))')" = 2 ]
