#!/usr/bin/env python3
"""Tree-sitter AST static checker for Nix Home Manager module independence.

Detects:
  - PARSE_ERROR: malformed or partially parsed Nix files (fail closed)
  - UNSUPPORTED_SYMLINK: symlinked input files (prevents exception spoofing)
  - UNKNOWN_NAMESPACE: files outside modules root without --namespace (fail closed)
  - IMPLICIT_GENERATED_FILE_READ: reads of config.xdg.configFile or config.home.file
  - CROSS_MODULE_CONFIG_READ: reads of config.modules.<other> outside the module's
    own namespace and outside declared shared interfaces.
"""

from __future__ import annotations

import argparse
import ctypes
import os
import sys
import warnings
from collections import Counter
from dataclasses import dataclass
from pathlib import Path

from tree_sitter import Language, Parser

MODULES_ROOT = Path("home/modules/modules")

# Explicit namespace overrides for modules whose directory/file path does not
# match their declared `options.modules.<...>` namespace.
NAMESPACE_OVERRIDES: dict[str, tuple[str, ...]] = {
    "home/modules/modules/shell/tools/awscli/default.nix": (
        "modules",
        "shell",
        "tools",
        "awscli2",
    ),
}

AttrPath = tuple[str | None, ...]


@dataclass(frozen=True)
class GrandfatherEntry:
    # Exact attribute-path tuple -> maximum permitted occurrence count in the file.
    counts: dict[AttrPath, int]
    reason: str


# Narrowly scoped grandfather list for existing violations.
# Keyed by (lexical_repo_relative_path, rule) with exact target tuples and
# occurrence counts so new reads, descendants, or extra occurrences are caught.
GRANDFATHERED: dict[tuple[str, str], GrandfatherEntry] = {
    (
        "home/modules/modules/ai/tools/skillspector.nix",
        "IMPLICIT_GENERATED_FILE_READ",
    ): GrandfatherEntry(
        counts={("home", "file"): 1},
        reason=(
            "Intentional exception: skillspector audits installed skill files "
            "by inspecting generated home.file entries."
        ),
    ),
    (
        "home/modules/modules/shell/zoxide/default.nix",
        "CROSS_MODULE_CONFIG_READ",
    ): GrandfatherEntry(
        counts={
            ("modules", "shell", "zsh", "enable"): 1,
            ("modules", "shell", "nushell", "enable"): 1,
        },
        reason="Tracked in nix-644: migrate to programs.zsh.enable / programs.nushell.enable.",
    ),
    (
        "home/modules/modules/desktop/window-managers/niri/default.nix",
        "CROSS_MODULE_CONFIG_READ",
    ): GrandfatherEntry(
        counts={
            ("modules", "desktop", "tools", "ocr", "enable"): 1,
            ("modules", "desktop", "tools", "ocr", "package"): 1,
            ("modules", "desktop", "tools", "satty", "enable"): 2,
            ("modules", "desktop", "tools", "satty", "package"): 1,
            ("modules", "desktop", "tools", "screen-recorder", "enable"): 1,
            ("modules", "desktop", "tools", "screen-recorder", "package"): 1,
        },
        reason="Tracked in nix-644: migrate to provider registration into niri keybindings.",
    ),
    (
        "home/modules/modules/desktop/window-managers/hyprland/default.nix",
        "CROSS_MODULE_CONFIG_READ",
    ): GrandfatherEntry(
        counts={
            ("modules", "desktop", "extensions", "rofi", "enable"): 1,
            ("modules", "desktop", "tools", "ocr", "enable"): 1,
            ("modules", "desktop", "tools", "ocr", "package"): 1,
            ("modules", "desktop", "tools", "satty", "enable"): 2,
            ("modules", "desktop", "tools", "satty", "package"): 1,
            ("modules", "desktop", "tools", "screen-recorder", "enable"): 1,
            ("modules", "desktop", "tools", "screen-recorder", "package"): 1,
        },
        reason="Tracked in nix-644: migrate to provider registration into hyprland keybindings.",
    ),
    (
        "home/modules/modules/desktop/editors/nixvim/default.nix",
        "CROSS_MODULE_CONFIG_READ",
    ): GrandfatherEntry(
        counts={
            ("modules", "desktop", "terminal", "ghostty", "enable"): 2,
            ("modules", "desktop", "terminal", "ghostty", "package"): 1,
        },
        reason="Tracked in nix-644: migrate to an explicit interface or standard option.",
    ),
    (
        "home/modules/modules/desktop/extensions/rofi/default.nix",
        "CROSS_MODULE_CONFIG_READ",
    ): GrandfatherEntry(
        counts={("modules", "desktop", "terminal", "ghostty", "package"): 1},
        reason="Existing default terminal reference; migrate to an explicit interface or neutral helper.",
    ),
    (
        "home/modules/modules/desktop/extensions/shortcut-overlay/default.nix",
        "CROSS_MODULE_CONFIG_READ",
    ): GrandfatherEntry(
        counts={
            ("modules", "desktop", "window-managers", "hyprland"): 1,
            ("modules", "desktop", "window-managers", "hyprland", "enable"): 1,
            ("modules", "desktop", "window-managers", "hyprland", "keybindings"): 1,
            ("modules", "desktop", "window-managers", "niri"): 1,
            ("modules", "desktop", "window-managers", "niri", "enable"): 1,
            ("modules", "desktop", "window-managers", "niri", "keybindings"): 1,
            ("modules", "desktop", "window-managers", "niri", "keybindings", None): 1,
        },
        reason="Intentional compositor keybinding aggregator; reads declared niri/hyprland keybindings.",
    ),
}


@dataclass(frozen=True)
class Violation:
    file: str
    line: int
    rule: str
    target: AttrPath
    message: str


def load_nix_language() -> Language:
    grammar_path = os.environ.get("TREE_SITTER_NIX_GRAMMAR")
    if not grammar_path:
        raise RuntimeError(
            "TREE_SITTER_NIX_GRAMMAR not set; run inside `nix develop -c ...`"
        )
    lib = ctypes.CDLL(grammar_path)
    lib.tree_sitter_nix.restype = ctypes.c_void_p
    with warnings.catch_warnings():
        warnings.simplefilter("ignore", DeprecationWarning)
        return Language(lib.tree_sitter_nix())


def format_attrpath(parts: AttrPath) -> str:
    rendered = []
    for part in parts:
        if part is None:
            rendered.append("<dynamic>")
        elif "." in part or " " in part:
            rendered.append(f'"{part}"')
        else:
            rendered.append(part)
    return ".".join(rendered)


def extract_attrpath(node, source: bytes) -> AttrPath:
    """Extract attrpath components as a tuple, preserving dynamic segments as None."""
    parts: list[str | None] = []
    for child in node.children:
        if child.type == ".":
            continue
        if child.type == "identifier":
            parts.append(source[child.start_byte : child.end_byte].decode("utf-8"))
        elif child.type == "string_expression":
            # Dynamic interpolation inside a string makes the key dynamic.
            if any(sub.type == "interpolation" for sub in child.children):
                parts.append(None)
            else:
                raw = source[child.start_byte : child.end_byte].decode("utf-8")
                if len(raw) >= 2 and raw[0] == '"' and raw[-1] == '"':
                    raw = raw[1:-1]
                parts.append(raw)
        else:
            # e.g. interpolation `${...}` or any unknown node
            parts.append(None)
    return tuple(parts)


def tuple_has_prefix(target: AttrPath, prefix: tuple[str, ...]) -> bool:
    if len(target) < len(prefix):
        return False
    return all(target[i] is not None and target[i] == prefix[i] for i in range(len(prefix)))


def is_shared_interface(target: AttrPath) -> bool:
    """Check whether `target` is a permitted shared interface read."""
    # `modules.home` and its descendants (e.g. configDirectory, username).
    if tuple_has_prefix(target, ("modules", "home")):
        return True
    # `modules.ai.agents`: exact registry read or `<provider>.enable` only.
    if target == ("modules", "ai", "agents"):
        return True
    if (
        len(target) == 5
        and target[0] == "modules"
        and target[1] == "ai"
        and target[2] == "agents"
        and target[3] is not None
        and target[4] == "enable"
    ):
        return True
    return False


def lexical_abs(path: Path, base: Path) -> Path:
    """Normalize a path lexically without resolving symlinks."""
    joined = path if path.is_absolute() else base / path
    return Path(os.path.normpath(str(joined)))


def lexical_rel_path(path: Path, repo_root: Path) -> str:
    abs_path = lexical_abs(path, Path.cwd())
    abs_root = lexical_abs(repo_root, Path.cwd())
    try:
        return abs_path.relative_to(abs_root).as_posix()
    except ValueError:
        return abs_path.as_posix()


def derive_namespace(
    path: Path,
    modules_root: Path,
    repo_root: Path,
) -> tuple[str, ...] | None:
    """Derive a module's own `modules.<...>` namespace from its lexical path.

    Matches Home Manager module discovery: if any ancestor directory under
    modules_root contains a `default.nix`, the shallowest such directory
    defines the module's namespace. Otherwise, the standalone `.nix` file's
    stem defines its namespace.
    """
    rel_repo = lexical_rel_path(path, repo_root)
    if rel_repo in NAMESPACE_OVERRIDES:
        return NAMESPACE_OVERRIDES[rel_repo]

    abs_path = lexical_abs(path, Path.cwd())
    abs_root = lexical_abs(modules_root, repo_root)
    try:
        rel = abs_path.relative_to(abs_root)
    except ValueError:
        return None

    parts = list(rel.parts)
    if not parts:
        return None

    cur = abs_root
    for idx in range(len(parts) - 1):
        cur = cur / parts[idx]
        if (cur / "default.nix").is_file():
            return ("modules", *parts[: idx + 1])

    if parts[-1] == "default.nix":
        parts = parts[:-1]
    elif parts[-1].endswith(".nix"):
        parts[-1] = parts[-1][:-4]
    return ("modules", *parts) if parts else None


def find_parse_error_line(root_node) -> int:
    stack = [root_node]
    while stack:
        node = stack.pop()
        if node.type == "ERROR" or node.is_missing:
            return node.start_point[0] + 1
        for child in reversed(node.children):
            if child.has_error or child.is_missing:
                stack.append(child)
    return 1


def unwrap_parens(node):
    while node is not None and node.type == "parenthesized_expression":
        inner = None
        for child in node.children:
            if child.is_named:
                inner = child
                break
        if inner is None:
            break
        node = inner
    return node


def resolve_config_path(
    node,
    source: bytes,
    env: dict[str, AttrPath | None],
) -> AttrPath | None:
    """If `node` statically evaluates to `config` or a selection on `config`, return its path tuple."""
    node = unwrap_parens(node)
    if node is None:
        return None
    if node.type == "variable_expression":
        name = source[node.start_byte : node.end_byte].decode("utf-8")
        return env.get(name)
    if node.type == "select_expression":
        expr = node.child_by_field_name("expression")
        attrpath = node.child_by_field_name("attrpath")
        if expr is not None and attrpath is not None:
            base = resolve_config_path(expr, source, env)
            if base is not None:
                return base + extract_attrpath(attrpath, source)
    return None


def extract_function_params(node, source: bytes) -> set[str]:
    """Return parameter names bound by a `function_expression`."""
    names: set[str] = set()
    universal = node.child_by_field_name("universal")
    if universal is not None:
        names.add(source[universal.start_byte : universal.end_byte].decode("utf-8"))
    formals = node.child_by_field_name("formals")
    if formals is not None:
        for child in formals.children:
            if child.type == "formal":
                name_node = child.child_by_field_name("name")
                if name_node is not None:
                    names.add(
                        source[name_node.start_byte : name_node.end_byte].decode("utf-8")
                    )
    return names


def check_file(
    path: Path,
    parser: Parser,
    own_namespace: tuple[str, ...] | None,
    *,
    repo_root: Path,
    use_grandfather: bool = True,
) -> list[Violation]:
    if path.is_symlink():
        return [
            Violation(
                file=str(path),
                line=1,
                rule="UNSUPPORTED_SYMLINK",
                target=(),
                message="Symlinked module files are not supported by module-independence check.",
            )
        ]

    if own_namespace is None:
        return [
            Violation(
                file=str(path),
                line=1,
                rule="UNKNOWN_NAMESPACE",
                target=(),
                message=(
                    "Could not derive module namespace from path; "
                    "pass --namespace or place file under --modules-root."
                ),
            )
        ]

    source = path.read_bytes()
    tree = parser.parse(source)
    if tree.root_node.has_error:
        err_line = find_parse_error_line(tree.root_node)
        return [
            Violation(
                file=str(path),
                line=err_line,
                rule="PARSE_ERROR",
                target=(),
                message="Failed to parse Nix file cleanly.",
            )
        ]

    raw_findings: list[tuple[int, str, AttrPath, str]] = []
    rel_path = lexical_rel_path(path, repo_root)

    def record_read(line: int, target: AttrPath) -> None:
        if tuple_has_prefix(target, ("xdg", "configFile")) or tuple_has_prefix(
            target, ("home", "file")
        ):
            raw_findings.append(
                (
                    line,
                    "IMPLICIT_GENERATED_FILE_READ",
                    target,
                    (
                        f"Reads generated file config.{format_attrpath(target)}; "
                        "use a neutral helper or explicit option instead."
                    ),
                )
            )
        elif len(target) >= 2 and target[0] == "modules":
            if not tuple_has_prefix(target, own_namespace) and not is_shared_interface(
                target
            ):
                raw_findings.append(
                    (
                        line,
                        "CROSS_MODULE_CONFIG_READ",
                        target,
                        (
                            f"Reads config.{format_attrpath(target)} outside own namespace "
                            f"'{format_attrpath(own_namespace)}'."
                        ),
                    )
                )

    def walk(node, env: dict[str, AttrPath | None], is_top_level: bool) -> None:
        ntype = node.type

        if ntype == "function_expression":
            params = extract_function_params(node, source)
            next_env = dict(env)
            for p in params:
                if is_top_level and p == "config":
                    next_env["config"] = ()
                else:
                    next_env[p] = None
            body = node.child_by_field_name("body")
            formals = node.child_by_field_name("formals")
            if formals is not None:
                walk(formals, next_env, False)
            if body is not None:
                walk(body, next_env, False)
            return

        if ntype == "let_expression":
            # First pass: collect bindings and shadow/alias names in `let`.
            binding_set = None
            for child in node.children:
                if child.type == "binding_set":
                    binding_set = child
                    break
            next_env = dict(env)
            if binding_set is not None:
                # Shadow all bound names first so mutually recursive bindings don't
                # accidentally inherit an outer `config` binding.
                simple_bindings: list[tuple[str, object]] = []
                for child in binding_set.children:
                    if child.type == "binding":
                        attrpath = child.child_by_field_name("attrpath")
                        expr = child.child_by_field_name("expression")
                        if attrpath is not None:
                            parts = extract_attrpath(attrpath, source)
                            if len(parts) == 1 and parts[0] is not None:
                                next_env[parts[0]] = None
                                if expr is not None:
                                    simple_bindings.append((parts[0], expr))
                    elif child.type == "inherit":
                        for attr in child.children:
                            if attr.type == "inherited_attrs":
                                for a in attr.children:
                                    if a.type == "identifier":
                                        aname = source[a.start_byte : a.end_byte].decode("utf-8")
                                        next_env[aname] = env.get(aname)
                    elif child.type == "inherit_from":
                        expr = child.child_by_field_name("expression")
                        base = resolve_config_path(expr, source, env) if expr is not None else None
                        for attr in child.children:
                            if attr.type == "inherited_attrs":
                                for a in attr.children:
                                    if a.type == "identifier":
                                        aname = source[a.start_byte : a.end_byte].decode("utf-8")
                                        next_env[aname] = (
                                            base + (aname,) if base is not None else None
                                        )
                # Resolve simple aliases against outer + already-resolved let bindings.
                for name, expr in simple_bindings:
                    resolved = resolve_config_path(expr, source, next_env)
                    if resolved is not None:
                        next_env[name] = resolved
                    else:
                        resolved_outer = resolve_config_path(expr, source, env)
                        if resolved_outer is not None:
                            next_env[name] = resolved_outer

            for child in node.children:
                walk(child, next_env, False)
            return

        if ntype == "select_expression":
            resolved = resolve_config_path(node, source, env)
            if resolved is not None:
                record_read(node.start_point[0] + 1, resolved)
                # Still walk default value (`or <default>`) if present, but do not
                # re-report prefixes of the same select_expression.
                default = node.child_by_field_name("default")
                if default is not None:
                    walk(default, env, False)
                return

        if ntype == "has_attr_expression":
            expr = node.child_by_field_name("expression")
            attrpath = node.child_by_field_name("attrpath")
            if expr is not None and attrpath is not None:
                base = resolve_config_path(expr, source, env)
                if base is not None:
                    record_read(
                        node.start_point[0] + 1,
                        base + extract_attrpath(attrpath, source),
                    )
                    return

        if ntype == "inherit_from":
            expr = node.child_by_field_name("expression")
            if expr is not None:
                base = resolve_config_path(expr, source, env)
                if base is not None:
                    for child in node.children:
                        if child.type == "inherited_attrs":
                            for attr in child.children:
                                if attr.type == "identifier":
                                    aname = source[attr.start_byte : attr.end_byte].decode("utf-8")
                                    record_read(attr.start_point[0] + 1, base + (aname,))
                                elif attr.type == "string_expression":
                                    if any(sub.type == "interpolation" for sub in attr.children):
                                        record_read(attr.start_point[0] + 1, base + (None,))
                                    else:
                                        raw = source[attr.start_byte : attr.end_byte].decode("utf-8")
                                        if len(raw) >= 2 and raw[0] == '"' and raw[-1] == '"':
                                            raw = raw[1:-1]
                                        record_read(attr.start_point[0] + 1, base + (raw,))
                    return

        for child in node.children:
            # Top-level source_code wraps the root expression.
            walk(child, env, is_top_level and ntype == "source_code")

    walk(tree.root_node, {}, True)

    # Apply exact-match + count-bounded grandfathering.
    used_counts: Counter[tuple[str, AttrPath]] = Counter()
    violations: list[Violation] = []
    for line, rule, target, message in raw_findings:
        exempt = False
        if use_grandfather:
            entry = GRANDFATHERED.get((rel_path, rule))
            if entry is not None:
                limit = entry.counts.get(target, 0)
                if used_counts[(rule, target)] < limit:
                    used_counts[(rule, target)] += 1
                    exempt = True
        if not exempt:
            violations.append(
                Violation(
                    file=str(path),
                    line=line,
                    rule=rule,
                    target=target,
                    message=message,
                )
            )
    return violations


def parse_args(argv: list[str]) -> argparse.Namespace:
    ap = argparse.ArgumentParser(
        description="Static tree-sitter-nix check for Home Manager module independence."
    )
    ap.add_argument(
        "--repo-root",
        type=Path,
        default=Path.cwd(),
        help="Repository root for lexical path normalization (default: current working directory).",
    )
    ap.add_argument(
        "--modules-root",
        type=Path,
        default=MODULES_ROOT,
        help="Root directory of reusable Home Manager modules (default: home/modules/modules).",
    )
    ap.add_argument(
        "--namespace",
        default=None,
        help="Explicit own namespace (e.g. modules.shell.zoxide) for all passed files.",
    )
    ap.add_argument(
        "--no-grandfather",
        action="store_true",
        help="Disable the grandfather list and report all violations.",
    )
    ap.add_argument(
        "files",
        nargs="*",
        help="Literal Nix file paths to check.",
    )
    return ap.parse_args(argv)


def main(argv: list[str]) -> int:
    args = parse_args(argv)
    if not args.files:
        return 0

    parser = Parser(load_nix_language())
    explicit_ns = tuple(args.namespace.split(".")) if args.namespace else None
    failed = False

    for file_str in args.files:
        path = Path(file_str)
        ns = explicit_ns or derive_namespace(path, args.modules_root, args.repo_root)
        try:
            violations = check_file(
                path,
                parser,
                ns,
                repo_root=args.repo_root,
                use_grandfather=not args.no_grandfather,
            )
        except OSError as exc:
            print(f"{path}: failed to read file: {exc}", file=sys.stderr)
            failed = True
            continue

        for v in violations:
            print(f"{v.file}:{v.line}: [{v.rule}] {v.message}", file=sys.stderr)
            failed = True

    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
