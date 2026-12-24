"""Copy the listed state from a home directory into a staging tree.

SQLite databases are snapshotted rather than copied, so that agents and
browsers can stay open while this runs.
"""

import fnmatch
import os
import shutil
import sqlite3
import stat
import sys
from pathlib import Path

SQLITE_MAGIC = b"SQLite format 3\x00"
SIDECARS = ("-wal", "-shm", "-journal")


def patterns(path):
    lines = Path(path).read_text().splitlines()
    return [line for line in lines if line and not line.startswith("#")]


def excluded(relative, excludes):
    parts = relative.split("/")
    for pattern in excludes:
        expected = pattern.split("/")
        # Match per component so that "*" never crosses a directory boundary.
        if len(parts) == len(expected) and all(
            map(fnmatch.fnmatchcase, parts, expected)
        ):
            return True
    return False


def is_sqlite(path):
    with open(path, "rb") as handle:
        return handle.read(len(SQLITE_MAGIC)) == SQLITE_MAGIC


def check(path):
    connection = sqlite3.connect(path)
    try:
        result = connection.execute("PRAGMA quick_check").fetchone()[0]
    except sqlite3.OperationalError as error:
        # Firefox indexes some tables with collations only it defines.
        if not str(error).startswith("no such collation sequence"):
            raise
        return
    finally:
        connection.close()
    if result != "ok":
        raise sqlite3.DatabaseError(f"integrity check failed: {result}")


def online_backup(source, target):
    connection = sqlite3.connect(f"{source.as_uri()}?mode=ro", uri=True, timeout=2)
    try:
        # backup() retries a locked database forever, so probe for a lock first.
        connection.execute("PRAGMA schema_version").fetchone()
        copy = sqlite3.connect(target)
        try:
            connection.backup(copy)
        finally:
            copy.close()
    finally:
        connection.close()


def raw_copy(source, target):
    """Copy a database that its owner holds exclusively, with its journals."""
    for suffix in ("", "-wal", "-journal"):
        sidecar = Path(f"{source}{suffix}")
        destination = Path(f"{target}{suffix}")
        destination.unlink(missing_ok=True)
        if sidecar.exists():
            shutil.copy2(sidecar, destination)


def copy_database(source, target, attempts=5):
    try:
        online_backup(source, target)
        check(target)
        return
    except sqlite3.Error:
        pass
    for attempt in range(attempts):
        target.unlink(missing_ok=True)
        raw_copy(source, target)
        try:
            check(target)
            return
        except sqlite3.Error:
            if attempt == attempts - 1:
                raise


def copy_entry(source, target):
    mode = source.lstat().st_mode
    if stat.S_ISLNK(mode):
        if os.path.realpath(source).startswith("/nix/store/"):
            return
        target.parent.mkdir(parents=True, exist_ok=True)
        os.symlink(os.readlink(source), target)
    elif stat.S_ISREG(mode):
        for suffix in SIDECARS:
            main = Path(str(source).removesuffix(suffix))
            if main != source and main.is_file() and is_sqlite(main):
                return
        target.parent.mkdir(parents=True, exist_ok=True)
        if is_sqlite(source):
            copy_database(source, target)
            shutil.copystat(source, target)
        else:
            shutil.copy2(source, target)


def walk(home, path, excludes):
    relative = path.relative_to(home).as_posix()
    if excluded(relative, excludes):
        return
    if path.is_dir() and not path.is_symlink():
        for child in sorted(path.iterdir()):
            yield from walk(home, child, excludes)
    else:
        yield path


def stage(home, destination, includes, excludes):
    """Return the files that could not be copied."""
    failures = []
    for include in includes:
        for root in sorted(home.glob(include)):
            try:
                for source in walk(home, root, excludes):
                    try:
                        copy_entry(source, destination / source.relative_to(home))
                    except FileNotFoundError:
                        pass  # Removed by its owner while we were walking.
                    except (OSError, sqlite3.Error) as error:
                        failures.append(f"{source}: {error}")
            except OSError as error:
                failures.append(f"{root}: {error}")
    return failures


def main():
    home, destination, paths, excludes = sys.argv[1:]
    os.umask(0o077)
    failures = stage(Path(home), Path(destination), patterns(paths), patterns(excludes))
    for failure in failures:
        print(f"not copied: {failure}", file=sys.stderr)
    return 3 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
