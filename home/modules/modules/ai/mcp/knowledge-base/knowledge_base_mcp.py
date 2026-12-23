#!/usr/bin/env python3
"""Read-only, folder-scoped MCP server and CLI for a Markdown knowledge base.

Enforces an explicit allowlist of vault-relative folders and an explicit
deny-list of private folders (such as personal journals). Hidden entries
(e.g. .obsidian, .git, .trash), path traversal, and symlinks escaping the
approved roots are rejected for both indexing and direct reads.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
from dataclasses import dataclass
from datetime import UTC, datetime
from pathlib import Path
from typing import Any

SERVER_NAME = "knowledge-base"
SERVER_VERSION = "0.1.0"
SUPPORTED_PROTOCOL_VERSIONS = ("2025-06-18", "2024-11-05")
DEFAULT_PROTOCOL_VERSION = "2025-06-18"
MAX_NOTE_BYTES = 1_048_576  # 1 MiB safety limit per note
MARKDOWN_EXTENSIONS = frozenset({".md", ".markdown"})

HEADING_RE = re.compile(r"^(#{1,6})\s+(.*?)\s*#*\s*$")
INLINE_TAG_RE = re.compile(r"(?<![A-Za-z0-9_/`])#([A-Za-z][A-Za-z0-9/_-]*)")
WIKILINK_RE = re.compile(r"\[\[([^\]|#]+)(?:#([^\]|]+))?(?:\|[^\]]+)?\]\]")
MDLINK_RE = re.compile(r"\[[^\]]*\]\(([^)]+)\)")
TOKEN_RE = re.compile(r"[a-z0-9][a-z0-9_-]*")


class ScopeError(ValueError):
    """Raised when a path or configuration violates the vault scope policy."""


def normalize_rel_folder(folder: str) -> str:
    """Validate and normalize a vault-relative folder path."""
    if "\x00" in folder:
        raise ScopeError("Folder path must not contain null bytes.")
    cleaned = folder.strip().strip("/")
    if not cleaned:
        raise ScopeError("Folder path must be a non-empty relative path.")
    if folder.startswith("/") or os.path.isabs(folder):
        raise ScopeError(f"Folder path must be relative to the vault: {folder!r}")
    parts = cleaned.split("/")
    for part in parts:
        if part in ("", ".", ".."):
            raise ScopeError(f"Folder path contains invalid segment: {folder!r}")
        if part.startswith("."):
            raise ScopeError(f"Hidden folder is not permitted: {folder!r}")
    return "/".join(parts)


def normalize_rel_note_path(rel_path: str) -> str:
    """Validate and normalize a vault-relative note path."""
    if "\x00" in rel_path:
        raise ScopeError("Note path must not contain null bytes.")
    cleaned = rel_path.strip()
    if not cleaned:
        raise ScopeError("Note path must not be empty.")
    if cleaned.startswith("/") or os.path.isabs(cleaned):
        raise ScopeError("Note path must be relative to the vault root.")
    parts = cleaned.split("/")
    for part in parts:
        if part in ("", ".", ".."):
            raise ScopeError(f"Invalid path segment in note path: {rel_path!r}")
        if part.startswith("."):
            raise ScopeError(f"Hidden paths are not accessible: {rel_path!r}")
    normalized = "/".join(parts)
    if Path(normalized).suffix.lower() not in MARKDOWN_EXTENSIONS:
        raise ScopeError(f"Only Markdown notes are accessible: {rel_path!r}")
    return normalized


def path_is_within(child: str, parent: str) -> bool:
    """Return True if normalized relative path `child` equals or is inside `parent`."""
    return child == parent or child.startswith(parent + "/")


def realpath_is_within(child: Path, parent: Path) -> bool:
    """Return True if resolved path `child` is equal to or inside resolved `parent`."""
    try:
        child.relative_to(parent)
        return True
    except ValueError:
        return False


def slugify_heading(text: str) -> str:
    """Normalize a heading string for case-insensitive matching."""
    return re.sub(r"\s+", " ", text.strip()).lower()


def parse_frontmatter(text: str) -> tuple[dict[str, Any], int]:
    """Parse simple YAML frontmatter without external dependencies.

    Returns (metadata, body_start_line_1indexed).
    """
    lines = text.splitlines()
    if not lines or lines[0].strip() != "---":
        return {}, 1

    end_idx = None
    for idx in range(1, len(lines)):
        if lines[idx].strip() in ("---", "..."):
            end_idx = idx
            break
    if end_idx is None:
        return {}, 1

    meta: dict[str, Any] = {}
    current_list_key: str | None = None
    for raw in lines[1:end_idx]:
        stripped = raw.strip()
        if not stripped or stripped.startswith("#"):
            continue
        if stripped.startswith("- ") and current_list_key is not None:
            item = stripped[2:].strip().strip("\"'")
            if item:
                meta.setdefault(current_list_key, []).append(item)
            continue
        current_list_key = None
        if ":" not in raw:
            continue
        key, _, val = raw.partition(":")
        key = key.strip().lower()
        val = val.strip()
        if not key:
            continue
        if not val:
            meta[key] = []
            current_list_key = key
        elif val.startswith("[") and val.endswith("]"):
            items = [
                part.strip().strip("\"'")
                for part in val[1:-1].split(",")
                if part.strip().strip("\"'")
            ]
            meta[key] = items
        else:
            meta[key] = val.strip("\"'")
    return meta, end_idx + 2


def extract_headings(lines: list[str], start_line: int = 1) -> list[dict[str, Any]]:
    """Extract Markdown headings outside fenced code blocks."""
    headings: list[dict[str, Any]] = []
    in_fence = False
    for line_no in range(start_line, len(lines) + 1):
        line = lines[line_no - 1]
        stripped = line.lstrip()
        if stripped.startswith("```") or stripped.startswith("~~~"):
            in_fence = not in_fence
            continue
        if in_fence:
            continue
        match = HEADING_RE.match(line)
        if match:
            headings.append(
                {
                    "level": len(match.group(1)),
                    "text": match.group(2).strip(),
                    "line": line_no,
                }
            )
    return headings


def extract_tags(
    meta: dict[str, Any], lines: list[str], start_line: int = 1
) -> list[str]:
    """Extract normalized tags from frontmatter and body (ignoring code fences)."""
    tags: set[str] = set()
    fm_tags = meta.get("tags", meta.get("tag", []))
    if isinstance(fm_tags, str):
        for part in re.split(r"[\s,]+", fm_tags):
            cleaned = part.lstrip("#").strip()
            if cleaned:
                tags.add(cleaned.lower())
    elif isinstance(fm_tags, list):
        for item in fm_tags:
            cleaned = str(item).lstrip("#").strip()
            if cleaned:
                tags.add(cleaned.lower())

    in_fence = False
    for line_no in range(start_line, len(lines) + 1):
        line = lines[line_no - 1]
        stripped = line.lstrip()
        if stripped.startswith("```") or stripped.startswith("~~~"):
            in_fence = not in_fence
            continue
        if in_fence:
            continue
        for match in INLINE_TAG_RE.finditer(line):
            tags.add(match.group(1).lower())
    return sorted(tags)


@dataclass(frozen=True)
class NoteRecord:
    rel_path: str
    folder: str
    title: str
    tags: tuple[str, ...]
    aliases: tuple[str, ...]
    headings: tuple[dict[str, Any], ...]
    mtime_ns: int
    size_bytes: int
    lines: tuple[str, ...]
    body_start_line: int
    frontmatter: dict[str, Any]

    @property
    def modified_iso(self) -> str:
        return datetime.fromtimestamp(self.mtime_ns / 1e9, tz=UTC).isoformat()

    def nearest_heading(self, line_no: int) -> str | None:
        current: str | None = None
        for h in self.headings:
            if h["line"] <= line_no:
                current = h["text"]
            else:
                break
        return current

    def citation(self, line_no: int | None = None, heading: str | None = None) -> str:
        if heading:
            return f"{self.rel_path}#{heading}"
        if line_no is not None:
            section = self.nearest_heading(line_no)
            if section:
                return f"{self.rel_path}#{section} (L{line_no})"
            return f"{self.rel_path}:L{line_no}"
        return self.rel_path

    def summary(self) -> dict[str, Any]:
        return {
            "path": self.rel_path,
            "folder": self.folder,
            "title": self.title,
            "tags": list(self.tags),
            "headings": [h["text"] for h in self.headings],
            "modified": self.modified_iso,
            "citation": self.rel_path,
        }


class ScopedVault:
    """Read-only view and on-demand index over an explicitly allowed vault subset."""

    def __init__(
        self,
        vault_path: str | Path,
        allowed_folders: list[str],
        private_folders: list[str],
        allow_direct_writes: bool = False,
    ) -> None:
        self.vault_path = Path(os.path.expanduser(str(vault_path)))
        self.allowed_folders = tuple(
            dict.fromkeys(normalize_rel_folder(f) for f in allowed_folders)
        )
        self.private_folders = tuple(
            dict.fromkeys(normalize_rel_folder(f) for f in private_folders)
        )
        self.allow_direct_writes = bool(allow_direct_writes)
        if not self.allowed_folders:
            raise ScopeError("At least one allowed folder must be configured.")
        for allowed in self.allowed_folders:
            for private in self.private_folders:
                if path_is_within(allowed, private) or path_is_within(private, allowed):
                    raise ScopeError(
                        f"Allowed folder {allowed!r} overlaps private folder {private!r}."
                    )
        self._cache: dict[str, NoteRecord] = {}

    def _resolved_vault_root(self) -> Path | None:
        if not self.vault_path.exists() or not self.vault_path.is_dir():
            return None
        return self.vault_path.resolve()

    def _private_real_roots(self, vault_real: Path) -> list[Path]:
        roots: list[Path] = []
        for private in self.private_folders:
            candidate = vault_real / private
            if candidate.exists():
                roots.append(candidate.resolve())
            else:
                roots.append(candidate)
        return roots

    def _allowed_real_roots(self, vault_real: Path) -> list[tuple[str, Path]]:
        private_roots = self._private_real_roots(vault_real)
        roots: list[tuple[str, Path]] = []
        for folder in self.allowed_folders:
            raw_dir = vault_real / folder
            if not raw_dir.exists() or not raw_dir.is_dir():
                continue
            if raw_dir.is_symlink():
                # Reject top-level folder symlinks that escape the vault or hit private roots.
                resolved = raw_dir.resolve()
                if not realpath_is_within(resolved, vault_real):
                    continue
                if any(realpath_is_within(resolved, p) for p in private_roots):
                    continue
            resolved = raw_dir.resolve()
            if not realpath_is_within(resolved, vault_real):
                continue
            if any(realpath_is_within(resolved, p) for p in private_roots):
                continue
            roots.append((folder, resolved))
        return roots

    def _is_rel_path_permitted(self, rel_path: str) -> str | None:
        """Return matching allowed folder if rel_path is allowed and not private."""
        for private in self.private_folders:
            if path_is_within(rel_path, private):
                return None
        for allowed in self.allowed_folders:
            if path_is_within(rel_path, allowed) and rel_path != allowed:
                return allowed
        return None

    def _resolve_approved_file(self, rel_path: str) -> tuple[str, Path]:
        normalized = normalize_rel_note_path(rel_path)
        allowed_folder = self._is_rel_path_permitted(normalized)
        if allowed_folder is None:
            raise ScopeError(
                f"Access denied: {normalized!r} is outside approved folders "
                f"{list(self.allowed_folders)}."
            )

        vault_real = self._resolved_vault_root()
        if vault_real is None:
            raise FileNotFoundError(f"Vault directory not found: {self.vault_path}")

        allowed_roots = dict(self._allowed_real_roots(vault_real))
        if allowed_folder not in allowed_roots:
            raise FileNotFoundError(
                f"Approved folder {allowed_folder!r} does not exist in vault."
            )
        allowed_real = allowed_roots[allowed_folder]
        private_roots = self._private_real_roots(vault_real)

        candidate = vault_real / normalized
        if not candidate.exists():
            raise FileNotFoundError(f"Note not found: {normalized}")

        resolved = candidate.resolve()
        if not resolved.is_file():
            raise ScopeError(f"Target is not a regular file: {normalized}")
        if not realpath_is_within(resolved, allowed_real):
            raise ScopeError(
                f"Access denied: {normalized!r} resolves outside approved folder {allowed_folder!r}."
            )
        if any(realpath_is_within(resolved, p) for p in private_roots):
            raise ScopeError(
                f"Access denied: {normalized!r} resolves inside a private folder."
            )
        return normalized, resolved

    def _load_note(
        self, rel_path: str, folder: str, resolved: Path
    ) -> NoteRecord | None:
        try:
            stat = resolved.stat()
        except OSError:
            return None
        if stat.st_size > MAX_NOTE_BYTES:
            return None

        cached = self._cache.get(rel_path)
        if (
            cached is not None
            and cached.mtime_ns == stat.st_mtime_ns
            and cached.size_bytes == stat.st_size
        ):
            return cached

        try:
            text = resolved.read_text(encoding="utf-8", errors="replace")
        except OSError:
            return None

        lines = text.splitlines()
        meta, body_start = parse_frontmatter(text)
        headings = extract_headings(lines, body_start)
        tags = extract_tags(meta, lines, body_start)

        raw_aliases = meta.get("aliases", meta.get("alias", []))
        if isinstance(raw_aliases, str):
            aliases = (raw_aliases,) if raw_aliases else ()
        elif isinstance(raw_aliases, list):
            aliases = tuple(str(a) for a in raw_aliases if str(a).strip())
        else:
            aliases = ()

        title = str(meta.get("title", "")).strip()
        if not title:
            h1 = next((h["text"] for h in headings if h["level"] == 1), None)
            title = h1 if h1 else Path(rel_path).stem

        record = NoteRecord(
            rel_path=rel_path,
            folder=folder,
            title=title,
            tags=tuple(tags),
            aliases=aliases,
            headings=tuple(headings),
            mtime_ns=stat.st_mtime_ns,
            size_bytes=stat.st_size,
            lines=tuple(lines),
            body_start_line=body_start,
            frontmatter=meta,
        )
        self._cache[rel_path] = record
        return record

    def build_index(self) -> list[NoteRecord]:
        """Scan ONLY approved folders and return sorted indexed NoteRecords."""
        vault_real = self._resolved_vault_root()
        if vault_real is None:
            self._cache.clear()
            return []

        private_roots = self._private_real_roots(vault_real)
        records: list[NoteRecord] = []
        seen_paths: set[str] = set()

        for folder, allowed_real in self._allowed_real_roots(vault_real):
            for dirpath, dirnames, filenames in os.walk(
                allowed_real, followlinks=False
            ):
                current_dir = Path(dirpath)
                # Prune hidden directories, symlinks, and any directory inside private_roots.
                kept_dirs: list[str] = []
                for dname in sorted(dirnames):
                    if dname.startswith("."):
                        continue
                    sub = current_dir / dname
                    if sub.is_symlink():
                        continue
                    sub_real = sub.resolve()
                    if not realpath_is_within(sub_real, allowed_real):
                        continue
                    if any(realpath_is_within(sub_real, p) for p in private_roots):
                        continue
                    kept_dirs.append(dname)
                dirnames[:] = kept_dirs

                for fname in sorted(filenames):
                    if fname.startswith("."):
                        continue
                    if Path(fname).suffix.lower() not in MARKDOWN_EXTENSIONS:
                        continue
                    fpath = current_dir / fname
                    try:
                        resolved = fpath.resolve()
                    except OSError:
                        continue
                    if not resolved.is_file():
                        continue
                    if not realpath_is_within(resolved, allowed_real):
                        continue
                    if any(realpath_is_within(resolved, p) for p in private_roots):
                        continue
                    rel_inside = fpath.relative_to(allowed_real).as_posix()
                    rel_path = f"{folder}/{rel_inside}"
                    if self._is_rel_path_permitted(rel_path) is None:
                        continue
                    record = self._load_note(rel_path, folder, resolved)
                    if record is not None:
                        records.append(record)
                        seen_paths.add(rel_path)

        # Drop deleted/removed notes from cache so stale entries never linger.
        for stale in list(self._cache.keys()):
            if stale not in seen_paths:
                del self._cache[stale]

        records.sort(key=lambda r: r.rel_path)
        return records

    def scope_info(self) -> dict[str, Any]:
        notes = self.build_index()
        writable_paths = (
            [str(self.vault_path / folder) for folder in self.allowed_folders]
            if self.allow_direct_writes
            else []
        )
        return {
            "mode": "read-only",
            "direct_writes_enabled": self.allow_direct_writes,
            "writable_paths": writable_paths,
            "vault_exists": self._resolved_vault_root() is not None,
            "allowed_folders": list(self.allowed_folders),
            "private_folders": list(self.private_folders),
            "indexed_note_count": len(notes),
            "indexed_paths": [n.rel_path for n in notes],
            "citation_format": "<vault-relative-path>#<Heading> (or <vault-relative-path>:L<line>)",
        }

    def list_notes(
        self,
        folder: str | None = None,
        tag: str | None = None,
        limit: int = 50,
    ) -> dict[str, Any]:
        limit = max(1, min(int(limit), 200))
        folder_filter = normalize_rel_folder(folder) if folder else None
        if folder_filter is not None and not any(
            path_is_within(folder_filter, a) for a in self.allowed_folders
        ):
            raise ScopeError(
                f"Folder {folder_filter!r} is outside approved folders {list(self.allowed_folders)}."
            )
        tag_filter = tag.lstrip("#").strip().lower() if tag else None

        notes = self.build_index()
        matched: list[dict[str, Any]] = []
        for note in notes:
            if folder_filter and not path_is_within(note.rel_path, folder_filter):
                continue
            if tag_filter and tag_filter not in note.tags:
                continue
            matched.append(note.summary())

        return {
            "total": len(matched),
            "returned": min(len(matched), limit),
            "notes": matched[:limit],
        }

    def search_notes(
        self,
        query: str,
        folder: str | None = None,
        tag: str | None = None,
        limit: int = 10,
    ) -> dict[str, Any]:
        cleaned_query = query.strip()
        if not cleaned_query:
            raise ValueError("Search query must not be empty.")
        limit = max(1, min(int(limit), 50))
        folder_filter = normalize_rel_folder(folder) if folder else None
        if folder_filter is not None and not any(
            path_is_within(folder_filter, a) for a in self.allowed_folders
        ):
            raise ScopeError(
                f"Folder {folder_filter!r} is outside approved folders {list(self.allowed_folders)}."
            )
        tag_filter = tag.lstrip("#").strip().lower() if tag else None

        q_lower = cleaned_query.lower()
        tokens = TOKEN_RE.findall(q_lower)
        notes = self.build_index()

        scored: list[tuple[float, dict[str, Any]]] = []
        for note in notes:
            if folder_filter and not path_is_within(note.rel_path, folder_filter):
                continue
            if tag_filter and tag_filter not in note.tags:
                continue

            score = 0.0
            title_lower = note.title.lower()
            path_lower = note.rel_path.lower()
            aliases_lower = [a.lower() for a in note.aliases]

            if q_lower in title_lower:
                score += 12.0
            if q_lower in path_lower:
                score += 8.0
            if any(q_lower in a for a in aliases_lower):
                score += 8.0
            if any(q_lower == t or q_lower in t for t in note.tags):
                score += 6.0

            heading_hits = [h for h in note.headings if q_lower in h["text"].lower()]
            score += 5.0 * len(heading_hits)

            snippets: list[dict[str, Any]] = []
            for idx, line in enumerate(note.lines, start=1):
                line_lower = line.lower()
                line_score = 0.0
                if q_lower in line_lower:
                    line_score += 4.0
                elif tokens:
                    token_hits = sum(1 for tok in tokens if tok in line_lower)
                    if token_hits > 0:
                        line_score += (2.0 * token_hits) / len(tokens)
                if line_score > 0:
                    score += line_score
                    if len(snippets) < 3:
                        snippets.append(
                            {
                                "line": idx,
                                "heading": note.nearest_heading(idx),
                                "text": line.strip()[:240],
                                "citation": note.citation(line_no=idx),
                            }
                        )

            if score == 0.0 and tokens:
                meta_blob = " ".join(
                    [title_lower, path_lower, *note.tags, *aliases_lower]
                )
                tok_hits = sum(1 for tok in tokens if tok in meta_blob)
                if tok_hits == len(tokens):
                    score += 3.0

            if score > 0.0:
                best_citation = (
                    snippets[0]["citation"]
                    if snippets
                    else (
                        note.citation(heading=heading_hits[0]["text"])
                        if heading_hits
                        else note.rel_path
                    )
                )
                scored.append(
                    (
                        score,
                        {
                            "path": note.rel_path,
                            "title": note.title,
                            "score": round(score, 2),
                            "tags": list(note.tags),
                            "citation": best_citation,
                            "snippets": snippets,
                        },
                    )
                )

        scored.sort(key=lambda item: (-item[0], item[1]["path"]))
        results = [item[1] for item in scored[:limit]]
        return {
            "query": cleaned_query,
            "total": len(scored),
            "returned": len(results),
            "results": results,
        }

    def read_note(
        self,
        path: str,
        start_line: int | None = None,
        end_line: int | None = None,
        heading: str | None = None,
    ) -> dict[str, Any]:
        normalized, resolved = self._resolve_approved_file(path)
        folder = self._is_rel_path_permitted(normalized)
        assert folder is not None
        record = self._load_note(normalized, folder, resolved)
        if record is None:
            raise OSError(
                f"Unable to read note (missing or exceeds size limit): {normalized}"
            )

        total_lines = len(record.lines)
        slice_start = 1
        slice_end = total_lines
        matched_heading: str | None = None

        if heading is not None:
            want = slugify_heading(heading)
            target_idx = None
            for i, h in enumerate(record.headings):
                if slugify_heading(h["text"]) == want:
                    target_idx = i
                    break
            if target_idx is None:
                raise KeyError(f"Heading {heading!r} not found in {normalized}")
            target = record.headings[target_idx]
            matched_heading = target["text"]
            slice_start = target["line"]
            slice_end = total_lines
            for nxt in record.headings[target_idx + 1 :]:
                if nxt["level"] <= target["level"]:
                    slice_end = nxt["line"] - 1
                    break

        if start_line is not None:
            slice_start = max(1, int(start_line))
        if end_line is not None:
            slice_end = min(total_lines, int(end_line))
        if slice_start > slice_end and total_lines > 0:
            slice_end = slice_start

        numbered_lines = [
            f"{ln}: {record.lines[ln - 1]}"
            for ln in range(slice_start, min(slice_end, total_lines) + 1)
        ]

        # Collect outgoing markdown/wikilinks; only advertise links that stay in approved scope.
        approved_links: list[str] = []
        raw_content = "\n".join(record.lines)
        for m in WIKILINK_RE.finditer(raw_content):
            approved_links.append(m.group(1).strip())
        for m in MDLINK_RE.finditer(raw_content):
            target_link = m.group(1).strip()
            if not target_link.startswith(("http://", "https://", "mailto:", "#")):
                approved_links.append(target_link)

        citation = (
            record.citation(heading=matched_heading)
            if matched_heading
            else (
                f"{record.rel_path}:L{slice_start}-L{slice_end}"
                if (start_line is not None or end_line is not None)
                else record.rel_path
            )
        )

        return {
            "path": record.rel_path,
            "title": record.title,
            "tags": list(record.tags),
            "headings": [h["text"] for h in record.headings],
            "modified": record.modified_iso,
            "total_lines": total_lines,
            "start_line": slice_start,
            "end_line": min(slice_end, total_lines),
            "citation": citation,
            "links": sorted(set(approved_links)),
            "content": "\n".join(numbered_lines),
        }


TOOLS_SCHEMA: list[dict[str, Any]] = [
    {
        "name": "kb_scope",
        "description": (
            "Return the read-only knowledge base scope: approved folders, "
            "private excluded folders, indexed note count, and citation format."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {},
            "additionalProperties": False,
        },
        "annotations": {
            "readOnlyHint": True,
            "destructiveHint": False,
            "idempotentHint": True,
            "openWorldHint": False,
        },
    },
    {
        "name": "list_notes",
        "description": (
            "List Markdown notes inside the approved read-only knowledge base folders. "
            "Private folders such as journal/ are never listed."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "folder": {
                    "type": "string",
                    "description": "Optional approved vault-relative folder prefix (e.g. 'notes' or 'notes/projects').",
                },
                "tag": {
                    "type": "string",
                    "description": "Optional tag filter (with or without leading '#').",
                },
                "limit": {
                    "type": "integer",
                    "minimum": 1,
                    "maximum": 200,
                    "default": 50,
                    "description": "Maximum number of notes to return.",
                },
            },
            "additionalProperties": False,
        },
        "annotations": {
            "readOnlyHint": True,
            "destructiveHint": False,
            "idempotentHint": True,
            "openWorldHint": False,
        },
    },
    {
        "name": "search_notes",
        "description": (
            "Search titles, headings, tags, and body text across the index built "
            "exclusively from approved read-only knowledge base folders. Returns "
            "ranked matches with snippets and citations."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "query": {
                    "type": "string",
                    "description": "Search terms or phrase.",
                },
                "folder": {
                    "type": "string",
                    "description": "Optional approved vault-relative folder prefix.",
                },
                "tag": {
                    "type": "string",
                    "description": "Optional tag filter.",
                },
                "limit": {
                    "type": "integer",
                    "minimum": 1,
                    "maximum": 50,
                    "default": 10,
                    "description": "Maximum number of results to return.",
                },
            },
            "required": ["query"],
            "additionalProperties": False,
        },
        "annotations": {
            "readOnlyHint": True,
            "destructiveHint": False,
            "idempotentHint": True,
            "openWorldHint": False,
        },
    },
    {
        "name": "read_note",
        "description": (
            "Read a Markdown note from an approved read-only folder by vault-relative path. "
            "Optionally slice by heading or line range. Rejects private folders, path traversal, "
            "and escaping symlinks."
        ),
        "inputSchema": {
            "type": "object",
            "properties": {
                "path": {
                    "type": "string",
                    "description": "Vault-relative path to an approved Markdown note (e.g. 'notes/architecture.md').",
                },
                "heading": {
                    "type": "string",
                    "description": "Optional exact heading text to return just that section.",
                },
                "start_line": {
                    "type": "integer",
                    "minimum": 1,
                    "description": "Optional 1-indexed start line.",
                },
                "end_line": {
                    "type": "integer",
                    "minimum": 1,
                    "description": "Optional 1-indexed end line (inclusive).",
                },
            },
            "required": ["path"],
            "additionalProperties": False,
        },
        "annotations": {
            "readOnlyHint": True,
            "destructiveHint": False,
            "idempotentHint": True,
            "openWorldHint": False,
        },
    },
]


def call_tool(
    vault: ScopedVault, name: str, arguments: dict[str, Any]
) -> dict[str, Any]:
    if name == "kb_scope":
        return vault.scope_info()
    if name == "list_notes":
        return vault.list_notes(
            folder=arguments.get("folder"),
            tag=arguments.get("tag"),
            limit=arguments.get("limit", 50),
        )
    if name == "search_notes":
        if "query" not in arguments or not isinstance(arguments["query"], str):
            raise ValueError("Missing required string argument 'query'.")
        return vault.search_notes(
            query=arguments["query"],
            folder=arguments.get("folder"),
            tag=arguments.get("tag"),
            limit=arguments.get("limit", 10),
        )
    if name == "read_note":
        if "path" not in arguments or not isinstance(arguments["path"], str):
            raise ValueError("Missing required string argument 'path'.")
        return vault.read_note(
            path=arguments["path"],
            start_line=arguments.get("start_line"),
            end_line=arguments.get("end_line"),
            heading=arguments.get("heading"),
        )
    raise KeyError(f"Unknown tool: {name}")


def handle_rpc_message(
    vault: ScopedVault, message: dict[str, Any]
) -> dict[str, Any] | None:
    req_id = message.get("id")
    method = message.get("method")
    params = message.get("params") or {}

    if not isinstance(method, str):
        if req_id is None:
            return None
        return {
            "jsonrpc": "2.0",
            "id": req_id,
            "error": {"code": -32600, "message": "Invalid Request"},
        }

    # JSON-RPC notifications have no id and expect no response.
    if req_id is None:
        return None

    if method == "initialize":
        requested = params.get("protocolVersion")
        version = (
            requested
            if isinstance(requested, str) and requested in SUPPORTED_PROTOCOL_VERSIONS
            else DEFAULT_PROTOCOL_VERSION
        )
        return {
            "jsonrpc": "2.0",
            "id": req_id,
            "result": {
                "protocolVersion": version,
                "capabilities": {"tools": {"listChanged": False}},
                "serverInfo": {"name": SERVER_NAME, "version": SERVER_VERSION},
            },
        }

    if method == "ping":
        return {"jsonrpc": "2.0", "id": req_id, "result": {}}

    if method == "tools/list":
        return {"jsonrpc": "2.0", "id": req_id, "result": {"tools": TOOLS_SCHEMA}}

    if method == "tools/call":
        tool_name = params.get("name")
        arguments = params.get("arguments") or {}
        if not isinstance(tool_name, str) or not isinstance(arguments, dict):
            return {
                "jsonrpc": "2.0",
                "id": req_id,
                "error": {"code": -32602, "message": "Invalid tools/call parameters"},
            }
        try:
            payload = call_tool(vault, tool_name, arguments)
            return {
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {
                    "content": [
                        {
                            "type": "text",
                            "text": json.dumps(payload, indent=2, sort_keys=True),
                        }
                    ],
                    "isError": False,
                },
            }
        except (ScopeError, FileNotFoundError, KeyError, ValueError, OSError) as exc:
            return {
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {
                    "content": [{"type": "text", "text": str(exc)}],
                    "isError": True,
                },
            }

    return {
        "jsonrpc": "2.0",
        "id": req_id,
        "error": {"code": -32601, "message": f"Method not found: {method}"},
    }


def run_mcp_stdio(vault: ScopedVault) -> int:
    for raw_line in sys.stdin:
        line = raw_line.strip()
        if not line:
            continue
        try:
            message = json.loads(line)
        except json.JSONDecodeError as exc:
            err = {
                "jsonrpc": "2.0",
                "id": None,
                "error": {"code": -32700, "message": f"Parse error: {exc}"},
            }
            sys.stdout.write(json.dumps(err) + "\n")
            sys.stdout.flush()
            continue
        if not isinstance(message, dict):
            continue
        response = handle_rpc_message(vault, message)
        if response is not None:
            sys.stdout.write(json.dumps(response) + "\n")
            sys.stdout.flush()
    return 0


def load_vault_from_args(args: argparse.Namespace) -> ScopedVault:
    cfg_data: dict[str, Any] = {}
    config_path = args.config or os.environ.get("KB_MCP_CONFIG")
    if config_path:
        with open(config_path, encoding="utf-8") as fh:
            cfg_data = json.load(fh)

    vault_path = (
        args.vault
        or os.environ.get("KB_VAULT_PATH")
        or cfg_data.get("vaultPath")
        or os.path.expanduser("~/Documents/Obsidian/main")
    )
    allowed = (
        args.allow
        if args.allow
        else (
            json.loads(os.environ["KB_ALLOWED_FOLDERS"])
            if "KB_ALLOWED_FOLDERS" in os.environ
            else cfg_data.get("allowedFolders", ["notes"])
        )
    )
    private = (
        args.private
        if args.private
        else (
            json.loads(os.environ["KB_PRIVATE_FOLDERS"])
            if "KB_PRIVATE_FOLDERS" in os.environ
            else cfg_data.get("privateFolders", ["journal"])
        )
    )
    allow_direct_writes = (
        args.allow_direct_writes
        if args.allow_direct_writes is not None
        else (
            os.environ["KB_ALLOW_DIRECT_WRITES"].lower() in ("1", "true", "yes")
            if "KB_ALLOW_DIRECT_WRITES" in os.environ
            else bool(cfg_data.get("allowDirectWrites", False))
        )
    )
    return ScopedVault(
        vault_path=vault_path,
        allowed_folders=allowed,
        private_folders=private,
        allow_direct_writes=allow_direct_writes,
    )


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="knowledge-base-mcp",
        description="Read-only, folder-scoped MCP server and CLI for an Obsidian vault.",
    )
    parser.add_argument("--config", help="Path to JSON scope config file.")
    parser.add_argument("--vault", help="Path to the Obsidian vault root.")
    parser.add_argument(
        "--allow",
        action="append",
        help="Vault-relative approved read-only folder (repeatable).",
    )
    parser.add_argument(
        "--private",
        action="append",
        help="Vault-relative private excluded folder (repeatable).",
    )
    parser.add_argument(
        "--allow-direct-writes",
        action=argparse.BooleanOptionalAction,
        default=None,
        help="Advertise approved folder paths as directly writable by coding agents.",
    )

    sub = parser.add_subparsers(dest="command")
    sub.add_parser("mcp", help="Run the stdio MCP server (default).")
    sub.add_parser(
        "scope", help="Print the active read-only scope and indexed note count."
    )

    p_list = sub.add_parser("list", help="List approved notes.")
    p_list.add_argument("--folder", help="Approved folder prefix.")
    p_list.add_argument("--tag", help="Tag filter.")
    p_list.add_argument("--limit", type=int, default=50)

    p_search = sub.add_parser("search", help="Search approved notes.")
    p_search.add_argument("query", help="Search query.")
    p_search.add_argument("--folder", help="Approved folder prefix.")
    p_search.add_argument("--tag", help="Tag filter.")
    p_search.add_argument("--limit", type=int, default=10)

    p_read = sub.add_parser("read", help="Read an approved note.")
    p_read.add_argument("path", help="Vault-relative path to note.")
    p_read.add_argument("--heading", help="Optional heading section.")
    p_read.add_argument("--start-line", type=int, help="Optional 1-indexed start line.")
    p_read.add_argument("--end-line", type=int, help="Optional 1-indexed end line.")
    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    vault = load_vault_from_args(args)
    cmd = args.command or "mcp"

    if cmd == "mcp":
        return run_mcp_stdio(vault)
    if cmd == "scope":
        print(json.dumps(vault.scope_info(), indent=2, sort_keys=True))
        return 0
    if cmd == "list":
        print(
            json.dumps(
                vault.list_notes(folder=args.folder, tag=args.tag, limit=args.limit),
                indent=2,
                sort_keys=True,
            )
        )
        return 0
    if cmd == "search":
        print(
            json.dumps(
                vault.search_notes(
                    query=args.query, folder=args.folder, tag=args.tag, limit=args.limit
                ),
                indent=2,
                sort_keys=True,
            )
        )
        return 0
    if cmd == "read":
        print(
            json.dumps(
                vault.read_note(
                    path=args.path,
                    start_line=args.start_line,
                    end_line=args.end_line,
                    heading=args.heading,
                ),
                indent=2,
                sort_keys=True,
            )
        )
        return 0
    parser.error(f"Unknown command: {cmd}")
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
