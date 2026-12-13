"""Materialize declared immutable skill sources, never execute their contents.

The caller supplies generated home-files plus an evaluation-time source manifest.
Only directories and regular files are copied; links must resolve inside an
explicit source. The CLI requires Nix store sources. Tests use isolated roots.
"""

import json
import os
from pathlib import Path
import shutil
import stat
import sys


class UnsafeSource(ValueError):
    pass


def open_nofollow(path, directory=False):
    """Open every canonical component without following replacement symlinks."""
    fd = os.open("/", os.O_RDONLY | os.O_DIRECTORY)
    try:
        for index, part in enumerate(path.parts[1:]):
            flags = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK
            if directory or index < len(path.parts) - 2:
                flags |= os.O_DIRECTORY
            child = os.open(part, flags, dir_fd=fd)
            os.close(fd)
            fd = child
        return fd
    except BaseException:
        os.close(fd)
        raise


def materialize(source, destination, roots):
    # Resolve metadata only. Authorization precedes opening any file contents.
    # Production roots are immutable store paths; no mutable HOME is trusted.
    roots = tuple(Path(os.path.abspath(root)) for root in roots)
    count = 0
    total = 0

    def copy(path, output, ancestors):
        nonlocal count, total
        count += 1
        if count > 100000 or len(ancestors) > 100:
            raise UnsafeSource("entry/depth budget exceeded")
        try:
            canonical = path.resolve(strict=True)
        except (OSError, RuntimeError) as exc:
            raise UnsafeSource(f"unresolvable link: {path}") from exc
        if not any(canonical == root or root in canonical.parents for root in roots):
            raise UnsafeSource(f"outside declared sources: {path}")
        metadata = canonical.lstat()
        if output == Path(destination) and not stat.S_ISDIR(metadata.st_mode):
            raise UnsafeSource(f"skill root is not a directory: {path}")
        identity = (metadata.st_dev, metadata.st_ino)
        if stat.S_ISDIR(metadata.st_mode):
            if identity in ancestors:
                raise UnsafeSource(f"directory cycle: {path}")
            fd = open_nofollow(canonical, directory=True)
            try:
                if not os.path.samestat(metadata, os.fstat(fd)):
                    raise UnsafeSource(f"changed directory: {path}")
                output.mkdir(mode=0o700)
                for name in sorted(os.listdir(fd)):
                    copy(canonical / name, output / name, ancestors | {identity})
            finally:
                os.close(fd)
        elif stat.S_ISREG(metadata.st_mode):
            total += metadata.st_size
            if total > 512 * 1024 * 1024:
                raise UnsafeSource("content budget exceeded")
            fd = open_nofollow(canonical)
            with os.fdopen(fd, "rb") as incoming:
                opened = os.fstat(incoming.fileno())
                if not stat.S_ISREG(opened.st_mode) or not os.path.samestat(metadata, opened):
                    raise UnsafeSource(f"changed file: {path}")
                with output.open("xb") as outgoing:
                    shutil.copyfileobj(incoming, outgoing)
            # Preserve executable identity, not write/setuid bits from artifacts.
            output.chmod(0o700 if metadata.st_mode & 0o111 else 0o600)
        else:
            raise UnsafeSource(f"not a regular file or directory: {path}")

    copy(Path(source), Path(destination), frozenset())


def main():
    source, destination, manifest, generation = sys.argv[1:]
    roots = json.loads(Path(manifest).read_text()) + [generation]
    if any(not str(root).startswith("/nix/store/") or ".." in Path(root).parts for root in roots):
        raise UnsafeSource("activation sources must be immutable Nix store paths")
    materialize(source, destination, roots)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, RuntimeError) as error:
        # repr prevents control characters in artifact names from forging logs.
        print(f"SkillSpector incomplete inspection: {str(error)!r}", file=sys.stderr)
        sys.exit(1)
