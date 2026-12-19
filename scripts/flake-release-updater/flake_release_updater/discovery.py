"""Structural flake.nix input discovery and flake.lock corroboration (nix-dsm.2)."""

from __future__ import annotations

import ctypes
import hashlib
import json
import os
import re
from dataclasses import dataclass
from functools import lru_cache
from pathlib import Path
from typing import Any

import tree_sitter

from .models import (
    SAFE_REF_RE,
    ByteSpan,
    DeclarationForm,
    ErrorCode,
    GitHubRefInfo,
    InputClassification,
    InputRecord,
    InventoryReport,
    LockCorroboration,
    LockCorroborationStatus,
    PlanError,
    validate_inventory,
)

GITHUB_SEGMENT_RE = re.compile(r"^[A-Za-z0-9_.-]+$")
COMMIT_SHA_RE = re.compile(r"^[0-9a-fA-F]{40}$")
STRICT_STABLE_SEMVER_RE = re.compile(
    r"^v?(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)"
    r"(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$"
)
ALLOWED_GITHUB_QUERY_KEYS = frozenset({"dir", "shallow", "submodules"})
QUERY_VALUE_INVALID_RE = re.compile(r"[\s#?\x00-\x1f\x7f]")
PERCENT_ESCAPE_RE = re.compile(r"%(?![0-9A-Fa-f]{2})")


@dataclass
class _RawInputDecl:
    name: str
    declaration_form: DeclarationForm
    binding_span: ByteSpan
    url_node: tree_sitter.Node
    is_flake: bool = True


@lru_cache(maxsize=4)
def load_nix_language(grammar_path: str | None = None) -> tree_sitter.Language:
    """Load the tree-sitter-nix language from TREE_SITTER_NIX_GRAMMAR or an explicit path."""
    resolved = grammar_path or os.environ.get("TREE_SITTER_NIX_GRAMMAR")
    if not resolved:
        raise RuntimeError(
            "TREE_SITTER_NIX_GRAMMAR environment variable is not set and no grammar_path was provided"
        )
    lib = ctypes.CDLL(resolved)
    lib.tree_sitter_nix.restype = ctypes.c_void_p
    return tree_sitter.Language(lib.tree_sitter_nix())


def parse_nix_source(
    source: bytes, *, grammar_path: str | Path | None = None
) -> tree_sitter.Tree:
    """Parse raw UTF-8 Nix source bytes into a tree-sitter CST without evaluating Nix."""
    lang = load_nix_language(str(grammar_path) if grammar_path is not None else None)
    parser = tree_sitter.Parser(lang)
    return parser.parse(source)


def node_to_byte_span(node: tree_sitter.Node) -> ByteSpan:
    """Convert a tree-sitter node to a 1-based line/col half-open ByteSpan."""
    return ByteSpan(
        start_byte=node.start_byte,
        end_byte=node.end_byte,
        start_line=node.start_point.row + 1,
        start_col=node.start_point.column + 1,
    )


def classify_github_ref(ref: str) -> InputClassification:
    """Conservatively classify a validated GitHub ref without network or annotations."""
    if COMMIT_SHA_RE.fullmatch(ref):
        return InputClassification.COMMIT_PIN
    if STRICT_STABLE_SEMVER_RE.fullmatch(ref):
        return InputClassification.CANDIDATE_SEMVER
    return InputClassification.BRANCH_OR_NON_SEMVER


def _parse_query_string(query: str) -> tuple[bool, str | None]:
    """Validate query parameters against the non-identity allowlist.

    Returns (is_valid, subdir).
    """
    if (
        not query
        or QUERY_VALUE_INVALID_RE.search(query)
        or PERCENT_ESCAPE_RE.search(query)
    ):
        return False, None
    subdir: str | None = None
    seen_keys: set[str] = set()
    for part in query.split("&"):
        if "=" not in part:
            return False, None
        key, value = part.split("=", 1)
        if key not in ALLOWED_GITHUB_QUERY_KEYS or not value or key in seen_keys:
            return False, None
        seen_keys.add(key)
        if key == "dir":
            subdir = value
    return True, subdir


def parse_github_url(
    url_literal: str,
    url_node: tree_sitter.Node,
    source: bytes,
) -> tuple[GitHubRefInfo | None, ByteSpan | None, InputClassification]:
    """Parse a literal double-quoted flake URL into GitHub metadata, ref span, and classification."""
    if not url_literal.startswith("github:"):
        return None, None, InputClassification.UNSUPPORTED_URL_FORM

    remainder = url_literal[len("github:") :]
    if "?" in remainder:
        path_part, query_part = remainder.split("?", 1)
        query_valid, subdir = _parse_query_string(query_part)
        if not query_valid:
            return None, None, InputClassification.UNSUPPORTED_URL_FORM
    else:
        path_part = remainder
        query_part = None
        subdir = None

    has_leading_slash = path_part.startswith("/")
    clean_path = path_part[1:] if has_leading_slash else path_part
    segments = clean_path.split("/")

    if len(segments) == 2:
        owner, repo = segments
        if not GITHUB_SEGMENT_RE.fullmatch(owner) or not GITHUB_SEGMENT_RE.fullmatch(
            repo
        ):
            return None, None, InputClassification.UNSUPPORTED_URL_FORM
        return (
            GitHubRefInfo(
                owner=owner,
                repo=repo,
                ref=None,
                query=query_part,
                subdir=subdir,
            ),
            None,
            InputClassification.NO_REF,
        )

    if len(segments) == 3 and not has_leading_slash:
        owner, repo, ref = segments
        if (
            not GITHUB_SEGMENT_RE.fullmatch(owner)
            or not GITHUB_SEGMENT_RE.fullmatch(repo)
            or not SAFE_REF_RE.fullmatch(ref)
        ):
            return None, None, InputClassification.UNSUPPORTED_URL_FORM

        # url_node is a double-quoted string_expression without escapes/interpolations.
        # Opening quote is 1 byte at url_node.start_byte.
        prefix_len = len("github:") + len(owner) + 1 + len(repo) + 1
        ref_start_byte = url_node.start_byte + 1 + prefix_len
        ref_end_byte = ref_start_byte + len(ref.encode("utf-8"))
        if source[ref_start_byte:ref_end_byte] != ref.encode("utf-8"):
            return None, None, InputClassification.UNSUPPORTED_URL_FORM

        ref_span = ByteSpan(
            start_byte=ref_start_byte,
            end_byte=ref_end_byte,
            start_line=url_node.start_point.row + 1,
            start_col=url_node.start_point.column + 1 + 1 + prefix_len,
        )
        return (
            GitHubRefInfo(
                owner=owner,
                repo=repo,
                ref=ref,
                query=query_part,
                subdir=subdir,
            ),
            ref_span,
            classify_github_ref(ref),
        )

    return None, None, InputClassification.UNSUPPORTED_URL_FORM


def _extract_attrpath_prefix(
    attrpath_node: tree_sitter.Node, source: bytes
) -> tuple[list[str], bool]:
    """Extract leading static attribute path segments and whether any segment is dynamic/escaped."""
    segments: list[str] = []
    for child in attrpath_node.children:
        if child.type == "identifier":
            segments.append(source[child.start_byte : child.end_byte].decode("utf-8"))
        elif child.type == "string_expression":
            literal = _extract_plain_string(child, source)
            if literal is None:
                return segments, True
            segments.append(literal)
        elif child.type in (".", "comment"):
            continue
        else:
            return segments, True
    return segments, False


def _extract_plain_string(node: tree_sitter.Node, source: bytes) -> str | None:
    """Extract a double-quoted string with no interpolations or escape sequences."""
    if node.type != "string_expression":
        return None
    fragments: list[str] = []
    for child in node.children:
        if child.type == '"':
            continue
        if child.type == "string_fragment":
            fragments.append(source[child.start_byte : child.end_byte].decode("utf-8"))
        else:
            return None
    return "".join(fragments)


def _has_interpolation(node: tree_sitter.Node) -> bool:
    """Return True if a CST node contains any Nix interpolation node."""
    if node.type == "interpolation":
        return True
    return any(_has_interpolation(child) for child in node.children)


def _binding_parts(
    binding_node: tree_sitter.Node,
) -> tuple[tree_sitter.Node | None, tree_sitter.Node | None]:
    """Return (attrpath_node, value_node) for a Nix binding node."""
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


def _binding_set_children(attrset_node: tree_sitter.Node) -> list[tree_sitter.Node]:
    """Return direct `binding` children of an `attrset_expression`."""
    bindings: list[tree_sitter.Node] = []
    for child in attrset_node.children:
        if child.type == "binding_set":
            for item in child.children:
                if item.type == "binding":
                    bindings.append(item)
    return bindings


def _parse_bool_literal(node: tree_sitter.Node, source: bytes) -> bool | None:
    if node.type == "variable_expression":
        text = source[node.start_byte : node.end_byte].decode("utf-8")
        if text == "true":
            return True
        if text == "false":
            return False
    return None


def _load_lock_state(
    lock_data: dict[str, Any] | None, lock_path: str | Path | None
) -> tuple[LockCorroborationStatus | None, dict[str, Any] | None]:
    """Load flake.lock into (error_status, parsed_json)."""
    if lock_data is not None:
        if (
            not isinstance(lock_data, dict)
            or not isinstance(lock_data.get("root"), str)
            or not isinstance(lock_data.get("nodes"), dict)
            or lock_data["root"] not in lock_data["nodes"]
        ):
            return LockCorroborationStatus.MALFORMED_LOCK, None
        return None, lock_data

    if lock_path is None:
        return LockCorroborationStatus.MISSING_LOCK_FILE, None

    path = Path(lock_path)
    if not path.exists():
        return LockCorroborationStatus.MISSING_LOCK_FILE, None

    try:
        parsed = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, UnicodeDecodeError, ValueError, RecursionError):
        return LockCorroborationStatus.MALFORMED_LOCK, None

    if (
        not isinstance(parsed, dict)
        or not isinstance(parsed.get("root"), str)
        or not isinstance(parsed.get("nodes"), dict)
        or parsed["root"] not in parsed["nodes"]
    ):
        return LockCorroborationStatus.MALFORMED_LOCK, None
    return None, parsed


def corroborate_with_lock(
    input_name: str,
    github: GitHubRefInfo | None,
    lock_error: LockCorroborationStatus | None,
    lock_json: dict[str, Any] | None,
) -> LockCorroboration:
    """Corroborate a discovered GitHub input against flake.lock without overriding flake.nix."""
    if github is None:
        return LockCorroboration(status=LockCorroborationStatus.NOT_APPLICABLE)

    if lock_error is not None or lock_json is None:
        return LockCorroboration(
            status=lock_error or LockCorroborationStatus.MISSING_LOCK_FILE
        )

    root_node = lock_json["nodes"].get(lock_json["root"])
    if not isinstance(root_node, dict):
        return LockCorroboration(status=LockCorroborationStatus.MALFORMED_LOCK)

    root_inputs = root_node.get("inputs")
    if root_inputs is None:
        return LockCorroboration(status=LockCorroborationStatus.MISSING_NODE)
    if not isinstance(root_inputs, dict):
        return LockCorroboration(status=LockCorroborationStatus.MALFORMED_LOCK)
    if input_name not in root_inputs:
        return LockCorroboration(status=LockCorroborationStatus.MISSING_NODE)

    node_key = root_inputs[input_name]
    if not isinstance(node_key, str) or node_key not in lock_json["nodes"]:
        return LockCorroboration(status=LockCorroborationStatus.MISSING_NODE)

    node = lock_json["nodes"][node_key]
    if not isinstance(node, dict):
        return LockCorroboration(status=LockCorroborationStatus.MALFORMED_LOCK)

    raw_original = node.get("original")
    raw_locked = node.get("locked")
    if (raw_original is not None and not isinstance(raw_original, dict)) or (
        raw_locked is not None and not isinstance(raw_locked, dict)
    ):
        return LockCorroboration(status=LockCorroborationStatus.MALFORMED_LOCK)

    original = raw_original or {}
    locked = raw_locked or {}

    raw_locked_rev = locked.get("rev")
    raw_orig_type = original.get("type")
    raw_orig_owner = original.get("owner")
    raw_orig_repo = original.get("repo")
    raw_orig_ref = original.get("ref")

    for field_val in (
        raw_locked_rev,
        raw_orig_type,
        raw_orig_owner,
        raw_orig_repo,
        raw_orig_ref,
    ):
        if field_val is not None and not isinstance(field_val, str):
            return LockCorroboration(status=LockCorroborationStatus.MALFORMED_LOCK)

    locked_rev = raw_locked_rev
    orig_type = raw_orig_type
    orig_owner = raw_orig_owner
    orig_repo = raw_orig_repo
    orig_ref = raw_orig_ref

    if (
        orig_type != "github"
        or orig_owner is None
        or orig_repo is None
        or orig_owner.lower() != github.owner.lower()
        or orig_repo.lower() != github.repo.lower()
    ):
        return LockCorroboration(
            status=LockCorroborationStatus.REPO_MISMATCH,
            locked_rev=locked_rev,
            original_owner=orig_owner,
            original_repo=orig_repo,
            original_ref=orig_ref,
        )

    if orig_ref != github.ref:
        return LockCorroboration(
            status=LockCorroborationStatus.STALE_REF,
            locked_rev=locked_rev,
            original_owner=orig_owner,
            original_repo=orig_repo,
            original_ref=orig_ref,
        )

    return LockCorroboration(
        status=LockCorroborationStatus.MATCHED,
        locked_rev=locked_rev,
        original_owner=orig_owner,
        original_repo=orig_repo,
        original_ref=orig_ref,
    )


def _find_top_level_attrset(root: tree_sitter.Node) -> tree_sitter.Node | None:
    for child in root.children:
        if child.type == "attrset_expression":
            return child
    return None


def _collect_nested_input(
    name: str,
    outer_binding: tree_sitter.Node,
    attrset_node: tree_sitter.Node,
    source: bytes,
    decls: dict[str, _RawInputDecl],
    flake_flags: dict[str, bool],
    errors: list[PlanError],
) -> None:
    if not name:
        errors.append(
            PlanError(
                code=ErrorCode.DISCOVERY_ERROR,
                line=outer_binding.start_point.row + 1,
                message="empty quoted input name is not allowed",
            )
        )
        return

    url_node: tree_sitter.Node | None = None
    is_flake = flake_flags.get(name, True)

    for inner in _binding_set_children(attrset_node):
        inner_attrpath, inner_val = _binding_parts(inner)
        if inner_attrpath is None or inner_val is None:
            continue
        inner_segs, inner_dynamic = _extract_attrpath_prefix(inner_attrpath, source)
        if inner_dynamic:
            if inner_segs and inner_segs[0] in ("inputs", "follows"):
                continue
            errors.append(
                PlanError(
                    code=ErrorCode.DISCOVERY_ERROR,
                    input_name=name,
                    line=inner.start_point.row + 1,
                    message=f"dynamic or escaped attribute name inside input {name!r} cannot be discovered without evaluation",
                )
            )
            return
        if inner_segs == ["url"]:
            if url_node is not None:
                errors.append(
                    PlanError(
                        code=ErrorCode.DISCOVERY_ERROR,
                        input_name=name,
                        line=inner.start_point.row + 1,
                        message=f"duplicate url declaration for input {name!r}",
                    )
                )
                return
            url_node = inner_val
        elif inner_segs == ["flake"]:
            flag = _parse_bool_literal(inner_val, source)
            if flag is not None:
                is_flake = flag
                flake_flags[name] = flag
                if name in decls:
                    decls[name].is_flake = flag
        # Ignore `follows`, `inputs.*`, and other nested metadata.

    if url_node is None:
        return

    if name in decls:
        errors.append(
            PlanError(
                code=ErrorCode.DISCOVERY_ERROR,
                input_name=name,
                line=outer_binding.start_point.row + 1,
                message=f"duplicate input declaration for {name!r}",
            )
        )
        return

    decls[name] = _RawInputDecl(
        name=name,
        declaration_form=DeclarationForm.NESTED,
        binding_span=node_to_byte_span(outer_binding),
        url_node=url_node,
        is_flake=is_flake,
    )


def _collect_inputs_binding_set(
    bindings: list[tree_sitter.Node],
    source: bytes,
    decls: dict[str, _RawInputDecl],
    flake_flags: dict[str, bool],
    errors: list[PlanError],
) -> None:
    for binding in bindings:
        attrpath, value = _binding_parts(binding)
        if attrpath is None or value is None:
            continue
        segs, is_dynamic = _extract_attrpath_prefix(attrpath, source)
        if is_dynamic:
            # Excluded nested overrides like `<name>.inputs.${dep}.follows` have static prefix [name, "inputs"].
            if len(segs) >= 2 and segs[1] in ("inputs", "follows"):
                continue
            errors.append(
                PlanError(
                    code=ErrorCode.DISCOVERY_ERROR,
                    input_name=segs[0] if segs and segs[0] else None,
                    line=binding.start_point.row + 1,
                    message="dynamic or escaped attribute name in flake inputs cannot be discovered without evaluation",
                )
            )
            continue

        if len(segs) == 2 and segs[1] == "url":
            name = segs[0]
            if not name:
                errors.append(
                    PlanError(
                        code=ErrorCode.DISCOVERY_ERROR,
                        line=binding.start_point.row + 1,
                        message="empty quoted input name is not allowed",
                    )
                )
                continue
            if name in decls:
                errors.append(
                    PlanError(
                        code=ErrorCode.DISCOVERY_ERROR,
                        input_name=name,
                        line=binding.start_point.row + 1,
                        message=f"duplicate url declaration for input {name!r}",
                    )
                )
                continue
            decls[name] = _RawInputDecl(
                name=name,
                declaration_form=DeclarationForm.DOTTED,
                binding_span=node_to_byte_span(binding),
                url_node=value,
                is_flake=flake_flags.get(name, True),
            )
        elif len(segs) == 2 and segs[1] == "flake":
            name = segs[0]
            flag = _parse_bool_literal(value, source)
            if flag is not None:
                flake_flags[name] = flag
                if name in decls:
                    decls[name].is_flake = flag
        elif len(segs) == 1 and value.type == "attrset_expression":
            _collect_nested_input(
                segs[0], binding, value, source, decls, flake_flags, errors
            )
        # Ignore `<name>.inputs.*`, `<name>.follows`, and other non-top-level overrides.


def discover_flake_source(
    source: bytes,
    *,
    flake_path: str = "<memory>",
    lock_data: dict[str, Any] | None = None,
    lock_path: str | Path | None = None,
    grammar_path: str | Path | None = None,
) -> InventoryReport:
    """Discover top-level flake inputs from raw flake.nix bytes without Nix evaluation."""
    flake_sha256 = hashlib.sha256(source).hexdigest()
    tree = parse_nix_source(source, grammar_path=grammar_path)
    errors: list[PlanError] = []

    if tree.root_node.has_error:
        errors.append(
            PlanError(
                code=ErrorCode.DISCOVERY_ERROR,
                line=tree.root_node.start_point.row + 1,
                message="flake.nix contains Nix syntax errors",
            )
        )
        return InventoryReport(
            flake_path=flake_path,
            flake_sha256=flake_sha256,
            inputs=[],
            errors=errors,
        )

    top_attrset = _find_top_level_attrset(tree.root_node)
    if top_attrset is None:
        errors.append(
            PlanError(
                code=ErrorCode.DISCOVERY_ERROR,
                line=1,
                message="flake.nix root expression is not an attribute set",
            )
        )
        return InventoryReport(
            flake_path=flake_path,
            flake_sha256=flake_sha256,
            inputs=[],
            errors=errors,
        )

    decls: dict[str, _RawInputDecl] = {}
    flake_flags: dict[str, bool] = {}

    for binding in _binding_set_children(top_attrset):
        attrpath, value = _binding_parts(binding)
        if attrpath is None or value is None:
            continue
        segs, is_dynamic = _extract_attrpath_prefix(attrpath, source)
        if not segs or segs[0] != "inputs":
            continue
        if is_dynamic:
            # Excluded nested overrides like `inputs.<name>.inputs.${dep}.follows` have static prefix ["inputs", name, "inputs"].
            if len(segs) >= 3 and segs[2] in ("inputs", "follows"):
                continue
            errors.append(
                PlanError(
                    code=ErrorCode.DISCOVERY_ERROR,
                    input_name=segs[1] if len(segs) >= 2 and segs[1] else None,
                    line=binding.start_point.row + 1,
                    message="dynamic or escaped attribute name in flake inputs cannot be discovered without evaluation",
                )
            )
            continue

        if segs == ["inputs"]:
            if value.type != "attrset_expression":
                errors.append(
                    PlanError(
                        code=ErrorCode.DISCOVERY_ERROR,
                        line=binding.start_point.row + 1,
                        message="top-level inputs attribute is not a literal attribute set",
                    )
                )
                continue
            _collect_inputs_binding_set(
                _binding_set_children(value), source, decls, flake_flags, errors
            )
        elif len(segs) == 3 and segs[2] == "url":
            name = segs[1]
            if not name:
                errors.append(
                    PlanError(
                        code=ErrorCode.DISCOVERY_ERROR,
                        line=binding.start_point.row + 1,
                        message="empty quoted input name is not allowed",
                    )
                )
                continue
            if name in decls:
                errors.append(
                    PlanError(
                        code=ErrorCode.DISCOVERY_ERROR,
                        input_name=name,
                        line=binding.start_point.row + 1,
                        message=f"duplicate url declaration for input {name!r}",
                    )
                )
                continue
            decls[name] = _RawInputDecl(
                name=name,
                declaration_form=DeclarationForm.DOTTED,
                binding_span=node_to_byte_span(binding),
                url_node=value,
                is_flake=flake_flags.get(name, True),
            )
        elif len(segs) == 3 and segs[2] == "flake":
            name = segs[1]
            flag = _parse_bool_literal(value, source)
            if flag is not None:
                flake_flags[name] = flag
                if name in decls:
                    decls[name].is_flake = flag
        elif len(segs) == 2 and value.type == "attrset_expression":
            _collect_nested_input(
                segs[1], binding, value, source, decls, flake_flags, errors
            )
        # Ignore `inputs.<name>.inputs.*` and `inputs.<name>.follows`.

    lock_error, lock_json = _load_lock_state(lock_data, lock_path)
    records: list[InputRecord] = []

    for name in sorted(decls):
        decl = decls[name]
        url_span = node_to_byte_span(decl.url_node)

        if decl.url_node.type == "string_expression":
            if _has_interpolation(decl.url_node):
                url_literal = None
                github = None
                ref_span = None
                classification = InputClassification.DYNAMIC_URL
            else:
                url_literal = _extract_plain_string(decl.url_node, source)
                if url_literal is None:
                    # Contains escape_sequence
                    github = None
                    ref_span = None
                    classification = InputClassification.UNSUPPORTED_URL_FORM
                else:
                    github, ref_span, classification = parse_github_url(
                        url_literal, decl.url_node, source
                    )
        elif (
            decl.url_node.type == "indented_string_expression"
            and not _has_interpolation(decl.url_node)
        ):
            url_literal = None
            github = None
            ref_span = None
            classification = InputClassification.UNSUPPORTED_URL_FORM
        else:
            url_literal = None
            github = None
            ref_span = None
            classification = InputClassification.DYNAMIC_URL

        corroboration = corroborate_with_lock(name, github, lock_error, lock_json)
        records.append(
            InputRecord(
                name=name,
                declaration_form=decl.declaration_form,
                is_flake=decl.is_flake,
                url_literal=url_literal,
                binding_span=decl.binding_span,
                url_span=url_span,
                ref_span=ref_span,
                github=github,
                classification=classification,
                annotation=None,
                lock_corroboration=corroboration,
            )
        )

    errors.sort(key=lambda err: (err.line or 0, err.input_name or "", err.code.value))
    report = InventoryReport(
        flake_path=flake_path,
        flake_sha256=flake_sha256,
        inputs=records,
        errors=errors,
    )
    validate_inventory(report)
    return report


def discover_flake_inputs(
    flake_path: str | Path,
    *,
    lock_path: str | Path | None = None,
    grammar_path: str | Path | None = None,
) -> InventoryReport:
    """Read flake.nix from disk and return a validated InventoryReport."""
    path = Path(flake_path)
    try:
        source = path.read_bytes()
    except OSError as exc:
        return InventoryReport(
            flake_path=str(path),
            flake_sha256=None,
            inputs=[],
            errors=[
                PlanError(
                    code=ErrorCode.IO_ERROR,
                    message=f"failed to read {path}: {exc}",
                )
            ],
        )

    resolved_lock = (
        Path(lock_path) if lock_path is not None else path.parent / "flake.lock"
    )
    return discover_flake_source(
        source,
        flake_path=str(path),
        lock_path=resolved_lock,
        grammar_path=grammar_path,
    )
