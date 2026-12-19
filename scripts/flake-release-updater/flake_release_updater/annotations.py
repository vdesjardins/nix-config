"""Adjacent `# nix-update:` annotation parsing, association, and RE2 validation (nix-dsm.3)."""

from __future__ import annotations

import hashlib
import re
from dataclasses import dataclass, replace
from pathlib import Path

import re2
import tree_sitter

from .discovery import parse_nix_source
from .models import (
    Annotation,
    AnnotationKind,
    ContractViolationError,
    ErrorCode,
    InputClassification,
    InputRecord,
    InventoryReport,
    PlanError,
    validate_inventory,
)

MAX_REGEX_LENGTH = 256

DIRECTIVE_PREFIX_RE = re.compile(r"^#\s*nix-update:(?P<raw_body>.*)$")

STRICT_STABLE_SEMVER_NO_PREFIX_RE = re.compile(
    r"^(?P<major>0|[1-9][0-9]*)\.(?P<minor>0|[1-9][0-9]*)\.(?P<patch>0|[1-9][0-9]*)"
    r"(?:\+(?P<build>[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?$"
)

STRICT_STABLE_SEMVER_OPTIONAL_V_RE = re.compile(
    r"^v?(?P<major>0|[1-9][0-9]*)\.(?P<minor>0|[1-9][0-9]*)\.(?P<patch>0|[1-9][0-9]*)"
    r"(?:\+(?P<build>[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?$"
)


@dataclass(frozen=True)
class ParsedSemVer:
    """Strict stable SemVer 2.0.0 components (no prerelease suffix)."""

    version: str
    major: int
    minor: int
    patch: int
    build_metadata: str | None = None


@dataclass(frozen=True)
class CompiledVersionRegex:
    """Validated RE2 full-tag regex with exactly one named `version` capture group."""

    pattern: str
    _compiled: re2._Regexp

    def match_tag(self, tag_name: str) -> ParsedSemVer | None:
        """Match a full tag string and return strict stable SemVer, or None if ineligible."""
        match = self._compiled.fullmatch(tag_name)
        if match is None:
            return None
        captured = match.group("version")
        if captured is None:
            return None
        return parse_strict_stable_semver(captured, allow_v_prefix=False)


@dataclass(frozen=True)
class _CommentEntry:
    line: int
    start_byte: int
    end_byte: int
    text: str
    is_comment_only: bool
    is_directive: bool
    raw_body: str | None


@dataclass(frozen=True)
class _BindingSpanInfo:
    start_line: int
    end_line: int
    start_byte: int
    end_byte: int
    owner_input: str | None
    is_excluded_non_input: bool


def parse_strict_stable_semver(
    value: str, *, allow_v_prefix: bool = False
) -> ParsedSemVer | None:
    """Parse a strict stable SemVer string (rejecting prereleases and leading zeros)."""
    regex = (
        STRICT_STABLE_SEMVER_OPTIONAL_V_RE
        if allow_v_prefix
        else STRICT_STABLE_SEMVER_NO_PREFIX_RE
    )
    match = regex.fullmatch(value)
    if match is None:
        return None
    try:
        major = int(match.group("major"))
        minor = int(match.group("minor"))
        patch = int(match.group("patch"))
    except ValueError:
        return None
    build = match.group("build")
    version = f"{major}.{minor}.{patch}"
    if build:
        version = f"{version}+{build}"
    return ParsedSemVer(
        version=version,
        major=major,
        minor=minor,
        patch=patch,
        build_metadata=build,
    )


def _scan_named_capture_groups(pattern: str) -> list[str]:
    """Return all named capture group names in order, honoring RE2 quoting and char classes."""
    names: list[str] = []
    i = 0
    n = len(pattern)
    in_char_class = False

    while i < n:
        ch = pattern[i]
        if ch == "\\":
            if i + 1 < n and pattern[i + 1] == "Q":
                # RE2 literal quote \Q...\E (works both inside and outside character classes).
                end_quote = pattern.find(r"\E", i + 2)
                if end_quote == -1:
                    break
                i = end_quote + 2
                continue
            i += 2
            continue
        if in_char_class:
            if ch == "[" and i + 1 < n and pattern[i + 1] in (":", "=", "."):
                # POSIX bracket expression [:...:], [=...=], [....] inside character class.
                delim = pattern[i + 1]
                close = pattern.find(f"{delim}]", i + 2)
                if close != -1:
                    i = close + 2
                    continue
            if ch == "]":
                in_char_class = False
            i += 1
            continue
        if ch == "[":
            in_char_class = True
            i += 1
            if i < n and pattern[i] == "^":
                i += 1
            if i < n and pattern[i] == "]":
                i += 1
            continue
        if ch == "(" and i + 2 < n and pattern[i + 1] == "?":
            if pattern[i + 2] == "P" and i + 3 < n and pattern[i + 3] == "<":
                end = pattern.find(">", i + 4)
                if end != -1:
                    names.append(pattern[i + 4 : end])
                    i = end + 1
                    continue
            elif pattern[i + 2] == "<":
                # RE2 does not support lookbehind (?<= / (?<!), so (?<name> is a named group.
                end = pattern.find(">", i + 3)
                if end != -1:
                    names.append(pattern[i + 3 : end])
                    i = end + 1
                    continue
        i += 1
    return names


def compile_version_regex(pattern: str) -> CompiledVersionRegex:
    """Validate and compile a `version-regex` pattern using linear-time google-re2.

    Enforces:
    - Non-empty pattern with length <= 256 characters.
    - Valid RE2 syntax (no backtracking / unsupported PCRE features).
    - Exactly one named capture group, named `version` (no duplicates, no extra named groups).
    """
    if not pattern:
        raise ValueError("version-regex pattern must not be empty")
    if len(pattern) > MAX_REGEX_LENGTH:
        raise ValueError(
            f"version-regex pattern length {len(pattern)} exceeds maximum of {MAX_REGEX_LENGTH} characters"
        )

    try:
        compiled = re2.compile(pattern)
    except re2.error as exc:
        raise ValueError(f"invalid RE2 version-regex {pattern!r}: {exc}") from exc

    group_names = list(compiled.groupindex.keys())
    if "version" not in compiled.groupindex:
        raise ValueError(
            f"version-regex {pattern!r} must define a named capture group 'version'"
        )
    if set(group_names) != {"version"}:
        extra = sorted(name for name in group_names if name != "version")
        raise ValueError(
            f"version-regex {pattern!r} must define only the 'version' named capture group "
            f"(found extra named groups: {', '.join(extra)})"
        )

    declared_names = _scan_named_capture_groups(pattern)
    version_count = sum(1 for name in declared_names if name == "version")
    if version_count != 1:
        raise ValueError(
            f"version-regex {pattern!r} must declare the 'version' named capture group exactly once "
            f"(found {version_count})"
        )

    return CompiledVersionRegex(pattern=pattern, _compiled=compiled)


def _find_root_attrset(tree: tree_sitter.Tree) -> tree_sitter.Node | None:
    for child in tree.root_node.children:
        if child.type == "attrset_expression":
            return child
    return None


def _extract_attrpath_segments(
    attrpath_node: tree_sitter.Node, source: bytes
) -> list[str]:
    """Extract static CST attrpath segments (identifiers and plain quoted strings)."""
    segments: list[str] = []
    for child in attrpath_node.children:
        if child.type == "identifier":
            segments.append(source[child.start_byte : child.end_byte].decode("utf-8"))
        elif child.type == "string_expression":
            parts: list[str] = []
            plain = True
            for sub in child.children:
                if sub.type == '"':
                    continue
                if sub.type == "string_fragment":
                    parts.append(source[sub.start_byte : sub.end_byte].decode("utf-8"))
                else:
                    plain = False
                    break
            if plain:
                segments.append("".join(parts))
            else:
                return segments
        elif child.type in (".", "comment"):
            continue
        else:
            return segments
    return segments


def _binding_parts(
    binding_node: tree_sitter.Node,
) -> tuple[tree_sitter.Node | None, tree_sitter.Node | None]:
    attrpath: tree_sitter.Node | None = None
    seen_eq = False
    value: tree_sitter.Node | None = None
    for child in binding_node.children:
        if child.type == "attrpath" and attrpath is None:
            attrpath = child
        elif child.type == "=" and not seen_eq:
            seen_eq = True
        elif seen_eq and child.type not in (";", "comment"):
            value = child
            break
    return attrpath, value


def _make_comment_entry(node: tree_sitter.Node, source: bytes) -> _CommentEntry | None:
    text = source[node.start_byte : node.end_byte].decode("utf-8", errors="replace")
    if not text.startswith("#"):
        return None
    line_start_byte = node.start_byte - node.start_point.column
    before = source[line_start_byte : node.start_byte]
    is_comment_only = before.strip() == b""
    match = DIRECTIVE_PREFIX_RE.match(text)
    return _CommentEntry(
        line=node.start_point.row + 1,
        start_byte=node.start_byte,
        end_byte=node.end_byte,
        text=text,
        is_comment_only=is_comment_only,
        is_directive=match is not None,
        raw_body=match.group("raw_body") if match is not None else None,
    )


def _collect_single_line_comments(
    node: tree_sitter.Node, source: bytes, out: list[_CommentEntry]
) -> None:
    if node.type == "comment":
        entry = _make_comment_entry(node, source)
        if entry is not None:
            out.append(entry)
        return
    for child in node.children:
        _collect_single_line_comments(child, source, out)


def _collect_inputs_scope_comments(
    root_attrset: tree_sitter.Node, source: bytes
) -> list[_CommentEntry]:
    """Collect single-line `#` comments in the top-level `inputs` scope.

    Per spec:
    - All `#` comments inside `inputs = { ... };` and `inputs.<name> = ...;` bindings.
    - Direct root-level `#` comments ONLY when immediately above (in a contiguous
      comment-only block) or trailing on the same line as a top-level `inputs.<name>`
      or `inputs = { ... }` binding. Unrelated root comments (e.g. above `outputs`)
      are excluded.
    """
    comments: list[_CommentEntry] = []
    root_direct_comments: list[_CommentEntry] = []
    top_inputs_start_lines: set[int] = set()
    top_inputs_end_lines: set[int] = set()

    def _visit_root(node: tree_sitter.Node) -> None:
        for child in node.children:
            if child.type == "comment":
                entry = _make_comment_entry(child, source)
                if entry is not None:
                    root_direct_comments.append(entry)
            elif child.type == "binding_set":
                _visit_root(child)
            elif child.type == "binding":
                attrpath, _ = _binding_parts(child)
                segs = (
                    _extract_attrpath_segments(attrpath, source)
                    if attrpath is not None
                    else []
                )
                if segs and segs[0] == "inputs":
                    top_inputs_start_lines.add(child.start_point.row + 1)
                    top_inputs_end_lines.add(child.end_point.row + 1)
                    _collect_single_line_comments(child, source, comments)

    _visit_root(root_attrset)

    root_comment_only_by_line = {
        c.line: c for c in root_direct_comments if c.is_comment_only
    }
    included_root_lines: set[int] = set()

    for start_line in top_inputs_start_lines:
        line = start_line - 1
        while line in root_comment_only_by_line:
            included_root_lines.add(line)
            line -= 1

    for c in root_direct_comments:
        if c.is_comment_only and c.line in included_root_lines:
            comments.append(c)
        elif not c.is_comment_only and c.line in top_inputs_end_lines:
            comments.append(c)

    comments.sort(key=lambda c: (c.line, c.start_byte))
    return comments


def _index_inputs_bindings(
    root_attrset: tree_sitter.Node, source: bytes
) -> tuple[
    dict[tuple[int, int], _BindingSpanInfo],
    dict[tuple[int, int], _BindingSpanInfo],
    list[_BindingSpanInfo],
]:
    """Index CST bindings inside the top-level `inputs` scope.

    Returns:
    - `binding_by_span`: maps `(binding.start_byte, binding.end_byte)` -> `_BindingSpanInfo`
    - `url_binding_by_value_span`: maps `(value.start_byte, value.end_byte)` -> owning `_BindingSpanInfo`
    - `all_bindings`: all bindings in the inputs scope (for same-line and excluded-binding checks)
    """
    binding_by_span: dict[tuple[int, int], _BindingSpanInfo] = {}
    url_binding_by_value_span: dict[tuple[int, int], _BindingSpanInfo] = {}
    all_bindings: list[_BindingSpanInfo] = []

    def _record_binding(
        node: tree_sitter.Node,
        value: tree_sitter.Node | None,
        owner_input: str | None,
        is_excluded: bool,
    ) -> _BindingSpanInfo:
        info = _BindingSpanInfo(
            start_line=node.start_point.row + 1,
            end_line=node.end_point.row + 1,
            start_byte=node.start_byte,
            end_byte=node.end_byte,
            owner_input=owner_input,
            is_excluded_non_input=is_excluded,
        )
        binding_by_span[(node.start_byte, node.end_byte)] = info
        if value is not None:
            url_binding_by_value_span[(value.start_byte, value.end_byte)] = info
        all_bindings.append(info)
        return info

    def _scan_nested_input_bindings(
        binding_set: tree_sitter.Node, owner_input: str | None, in_subinputs: bool
    ) -> None:
        for child in binding_set.children:
            if child.type != "binding":
                continue
            attrpath, val = _binding_parts(child)
            segs = (
                _extract_attrpath_segments(attrpath, source)
                if attrpath is not None
                else []
            )
            is_excluded = (
                in_subinputs
                or "follows" in segs
                or (bool(segs) and segs[0] == "inputs")
            )
            _record_binding(child, val, owner_input, is_excluded)
            if val is not None and val.type == "attrset_expression":
                for sub in val.children:
                    if sub.type == "binding_set":
                        _scan_nested_input_bindings(
                            sub,
                            owner_input=owner_input,
                            in_subinputs=is_excluded,
                        )

    def _scan_inputs_attrset(binding_set: tree_sitter.Node) -> None:
        for child in binding_set.children:
            if child.type != "binding":
                continue
            attrpath, val = _binding_parts(child)
            segs = (
                _extract_attrpath_segments(attrpath, source)
                if attrpath is not None
                else []
            )
            owner = segs[0] if segs else None
            is_excluded = "follows" in segs or (len(segs) >= 2 and segs[1] == "inputs")
            _record_binding(child, val, owner, is_excluded)
            if val is not None and val.type == "attrset_expression":
                for sub in val.children:
                    if sub.type == "binding_set":
                        _scan_nested_input_bindings(
                            sub,
                            owner_input=owner,
                            in_subinputs=is_excluded,
                        )

    for child in root_attrset.children:
        if child.type != "binding_set":
            continue
        for binding in child.children:
            if binding.type != "binding":
                continue
            attrpath, val = _binding_parts(binding)
            segs = (
                _extract_attrpath_segments(attrpath, source)
                if attrpath is not None
                else []
            )
            if not segs or segs[0] != "inputs":
                continue
            if len(segs) == 1:
                if val is not None and val.type == "attrset_expression":
                    for sub in val.children:
                        if sub.type == "binding_set":
                            _scan_inputs_attrset(sub)
            else:
                owner = segs[1]
                is_excluded = "follows" in segs or (
                    len(segs) >= 3 and segs[2] == "inputs"
                )
                _record_binding(binding, val, owner, is_excluded)
                if val is not None and val.type == "attrset_expression":
                    for sub in val.children:
                        if sub.type == "binding_set":
                            _scan_nested_input_bindings(
                                sub,
                                owner_input=owner,
                                in_subinputs=is_excluded,
                            )

    return binding_by_span, url_binding_by_value_span, all_bindings


def _preceding_comment_block(
    target_line: int, comment_only_by_line: dict[int, _CommentEntry]
) -> list[_CommentEntry]:
    """Return contiguous comment-only lines immediately preceding `target_line`."""
    block: list[_CommentEntry] = []
    line = target_line - 1
    while line in comment_only_by_line:
        block.append(comment_only_by_line[line])
        line -= 1
    block.reverse()
    return block


def _parse_directive_body(
    raw_body: str, line: int, flake_path: str, input_name: str | None
) -> tuple[Annotation | None, CompiledVersionRegex | None, PlanError | None]:
    """Parse and validate the body of a `# nix-update:` directive."""
    body = raw_body.strip(" \t\r")
    loc = f"{flake_path}:{line}"
    if not body:
        return (
            None,
            None,
            PlanError(
                code=ErrorCode.ANNOTATION_ERROR,
                message=f"{loc}: empty '# nix-update:' directive",
                input_name=input_name,
                line=line,
            ),
        )

    if body == "skip":
        return Annotation(kind=AnnotationKind.SKIP, line=line, pattern=None), None, None

    if body.startswith("version-regex="):
        pattern = body[len("version-regex=") :]
        try:
            compiled = compile_version_regex(pattern)
        except ValueError as exc:
            return (
                None,
                None,
                PlanError(
                    code=ErrorCode.ANNOTATION_ERROR,
                    message=f"{loc}: {exc}",
                    input_name=input_name,
                    line=line,
                ),
            )
        return (
            Annotation(kind=AnnotationKind.VERSION_REGEX, line=line, pattern=pattern),
            compiled,
            None,
        )

    return (
        None,
        None,
        PlanError(
            code=ErrorCode.ANNOTATION_ERROR,
            message=f"{loc}: unknown or malformed '# nix-update:' directive {body!r}",
            input_name=input_name,
            line=line,
        ),
    )


def apply_annotations(
    report: InventoryReport,
    source: bytes,
    *,
    grammar_path: str | Path | None = None,
) -> InventoryReport:
    """Attach and validate adjacent `# nix-update:` annotations on a discovered InventoryReport.

    - Verifies `report.flake_sha256` matches `source` before reading spans.
    - Associates comments deterministically via CST bindings owning `binding_span` and `url_span`.
    - Rejects orphaned, ambiguous, duplicate, conflicting, or malformed directives.
    - Rejects directives attached to `follows` or nested `inputs.<subinput>` bindings,
      including same-line intervening bindings.
    - Validates `version-regex` via RE2 and ensures it matches the input's current ref
      with a strict stable SemVer capture.
    - Never mutates `source`; preserves all existing errors and returns a validated
      `InventoryReport`.
    """
    if report.flake_sha256 is not None:
        actual_sha = hashlib.sha256(source).hexdigest()
        if actual_sha != report.flake_sha256:
            raise ContractViolationError(
                f"source SHA-256 {actual_sha} does not match InventoryReport.flake_sha256 "
                f"{report.flake_sha256}"
            )

    tree = parse_nix_source(source, grammar_path=grammar_path)
    root_attrset = _find_root_attrset(tree)
    if root_attrset is None:
        return report

    comments = _collect_inputs_scope_comments(root_attrset, source)
    if not any(c.is_directive for c in comments):
        return report

    binding_by_span, url_binding_by_value_span, all_bindings = _index_inputs_bindings(
        root_attrset, source
    )

    comment_only_by_line: dict[int, _CommentEntry] = {
        c.line: c for c in comments if c.is_comment_only
    }
    inline_by_line: dict[int, _CommentEntry] = {
        c.line: c for c in comments if not c.is_comment_only
    }

    # Index bindings ending on each line (sorted by end_byte) to detect intervening bindings.
    bindings_ending_on_line: dict[int, list[_BindingSpanInfo]] = {}
    for b in all_bindings:
        bindings_ending_on_line.setdefault(b.end_line, []).append(b)
    for blist in bindings_ending_on_line.values():
        blist.sort(key=lambda b: b.end_byte)

    excluded_by_start_line: dict[int, _BindingSpanInfo] = {}
    excluded_by_end_line: dict[int, _BindingSpanInfo] = {}
    for b in all_bindings:
        if b.is_excluded_non_input:
            excluded_by_start_line.setdefault(b.start_line, b)
            excluded_by_end_line[b.end_line] = b

    directive_attachments: dict[int, list[str]] = {
        c.line: [] for c in comments if c.is_directive
    }
    input_directives: dict[str, list[_CommentEntry]] = {
        item.name: [] for item in report.inputs
    }

    for item in report.inputs:
        outer_info = binding_by_span.get(
            (item.binding_span.start_byte, item.binding_span.end_byte)
        )
        url_info = url_binding_by_value_span.get(
            (item.url_span.start_byte, item.url_span.end_byte)
        )

        binding_start_line = (
            outer_info.start_line
            if outer_info is not None
            else item.binding_span.start_line
        )
        binding_end_line = (
            outer_info.end_line
            if outer_info is not None
            else item.binding_span.start_line
        )
        binding_end_byte = (
            outer_info.end_byte
            if outer_info is not None
            else item.binding_span.end_byte
        )

        url_start_line = (
            url_info.start_line if url_info is not None else item.url_span.start_line
        )
        url_end_line = (
            url_info.end_line if url_info is not None else item.url_span.start_line
        )
        url_end_byte = (
            url_info.end_byte if url_info is not None else item.url_span.end_byte
        )

        candidate_entries: dict[int, _CommentEntry] = {}

        # 1. Preceding contiguous comment-only block above outer binding_span.
        for entry in _preceding_comment_block(binding_start_line, comment_only_by_line):
            if entry.is_directive:
                candidate_entries[entry.line] = entry

        # 2. Preceding contiguous comment-only block above inner `url = ...;` binding.
        if url_start_line != binding_start_line:
            for entry in _preceding_comment_block(url_start_line, comment_only_by_line):
                if entry.is_directive:
                    candidate_entries[entry.line] = entry

        # 3. Trailing inline comment on the `url = ...;` terminating line or one-line nested
        #    binding closing line, ONLY if no excluded/other non-URL binding intervenes before it.
        def _can_attach_inline(
            end_line: int, target_end_byte: int, input_name: str = item.name
        ) -> _CommentEntry | None:
            entry = inline_by_line.get(end_line)
            if entry is None or not entry.is_directive:
                return None
            if entry.start_byte < target_end_byte:
                return None
            # Reject if an intervening non-URL/excluded binding ends after target_end_byte
            # and before the comment on the same line.
            for other in bindings_ending_on_line.get(end_line, ()):
                if target_end_byte < other.end_byte <= entry.start_byte:
                    # Allow another top-level input URL binding to also claim the line so
                    # the multi-input ambiguity check below catches it.
                    if other.is_excluded_non_input or (
                        (other.start_byte, other.end_byte) not in binding_by_span
                    ):
                        return None
                    # Check if `other` is a non-URL sibling binding (e.g. `a.flake = false;`).
                    if other.owner_input == input_name:
                        return None
            return entry

        inline_url = _can_attach_inline(url_end_line, url_end_byte)
        if inline_url is not None:
            candidate_entries[inline_url.line] = inline_url

        if binding_start_line == binding_end_line:
            inline_outer = _can_attach_inline(binding_end_line, binding_end_byte)
            if inline_outer is not None:
                candidate_entries[inline_outer.line] = inline_outer

        for line, entry in sorted(candidate_entries.items()):
            directive_attachments[line].append(item.name)
            input_directives[item.name].append(entry)

    new_errors: list[PlanError] = []
    ambiguous_lines: set[int] = set()

    for comment in comments:
        if not comment.is_directive:
            continue
        attached = directive_attachments[comment.line]
        loc = f"{report.flake_path}:{comment.line}"
        if len(attached) == 0:
            excluded_match: _BindingSpanInfo | None = None
            if not comment.is_comment_only and comment.line in excluded_by_end_line:
                excluded_match = excluded_by_end_line[comment.line]
            elif (
                comment.is_comment_only and (comment.line + 1) in excluded_by_start_line
            ):
                excluded_match = excluded_by_start_line[comment.line + 1]

            if excluded_match is not None:
                new_errors.append(
                    PlanError(
                        code=ErrorCode.ANNOTATION_ERROR,
                        message=(
                            f"{loc}: '# nix-update:' directive cannot be attached to a "
                            "'follows' or nested 'inputs.<subinput>' binding"
                        ),
                        input_name=excluded_match.owner_input,
                        line=comment.line,
                    )
                )
            else:
                new_errors.append(
                    PlanError(
                        code=ErrorCode.ANNOTATION_ERROR,
                        message=(
                            f"{loc}: orphaned '# nix-update:' directive is not adjacent to "
                            "any top-level input declaration"
                        ),
                        input_name=None,
                        line=comment.line,
                    )
                )
        elif len(attached) > 1:
            ambiguous_lines.add(comment.line)
            new_errors.append(
                PlanError(
                    code=ErrorCode.ANNOTATION_ERROR,
                    message=(
                        f"{loc}: ambiguous '# nix-update:' directive matches multiple inputs "
                        f"({', '.join(sorted(attached))})"
                    ),
                    input_name=None,
                    line=comment.line,
                )
            )

    updated_inputs: list[InputRecord] = []
    for item in report.inputs:
        directives = [
            d for d in input_directives[item.name] if d.line not in ambiguous_lines
        ]
        if not directives:
            updated_inputs.append(item)
            continue

        if len(directives) > 1:
            lines_str = ", ".join(str(d.line) for d in directives)
            new_errors.append(
                PlanError(
                    code=ErrorCode.ANNOTATION_ERROR,
                    message=(
                        f"{report.flake_path}:{directives[0].line}: input {item.name!r} has "
                        f"multiple '# nix-update:' directives (lines {lines_str})"
                    ),
                    input_name=item.name,
                    line=directives[0].line,
                )
            )
            updated_inputs.append(item)
            continue

        entry = directives[0]
        assert entry.raw_body is not None
        annotation, compiled, parse_err = _parse_directive_body(
            entry.raw_body, entry.line, report.flake_path, item.name
        )
        if parse_err is not None or annotation is None:
            if parse_err is not None:
                new_errors.append(parse_err)
            updated_inputs.append(item)
            continue

        if annotation.kind == AnnotationKind.SKIP:
            updated_inputs.append(
                replace(
                    item,
                    annotation=annotation,
                    classification=InputClassification.SKIPPED_BY_ANNOTATION,
                )
            )
            continue

        # AnnotationKind.VERSION_REGEX
        assert compiled is not None
        loc = f"{report.flake_path}:{annotation.line}"
        if item.github is None or item.github.ref is None or item.ref_span is None:
            new_errors.append(
                PlanError(
                    code=ErrorCode.ANNOTATION_ERROR,
                    message=(
                        f"{loc}: 'version-regex' on input {item.name!r} requires a literal "
                        "GitHub URL with an explicit ref"
                    ),
                    input_name=item.name,
                    line=annotation.line,
                )
            )
            updated_inputs.append(item)
            continue

        matched_current = compiled.match_tag(item.github.ref)
        if matched_current is None:
            new_errors.append(
                PlanError(
                    code=ErrorCode.ANNOTATION_ERROR,
                    message=(
                        f"{loc}: 'version-regex' {annotation.pattern!r} on input {item.name!r} "
                        f"does not match current ref {item.github.ref!r} as strict stable SemVer"
                    ),
                    input_name=item.name,
                    line=annotation.line,
                )
            )
            updated_inputs.append(item)
            continue

        # Precedence: commit_pin stays commit_pin; otherwise candidate_custom_regex.
        new_classification = (
            InputClassification.COMMIT_PIN
            if item.classification == InputClassification.COMMIT_PIN
            else InputClassification.CANDIDATE_CUSTOM_REGEX
        )
        updated_inputs.append(
            replace(
                item,
                annotation=annotation,
                classification=new_classification,
            )
        )

    all_errors = sorted(
        [*report.errors, *new_errors],
        key=lambda e: (e.line or 0, e.input_name or "", e.code.value),
    )
    result = replace(report, inputs=updated_inputs, errors=all_errors)
    validate_inventory(result)
    return result
