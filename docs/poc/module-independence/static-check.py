#!/usr/bin/env python3
"""Non-production PoC: Tree-sitter AST static checker for Nix module independence.

Detects:
  - IMPLICIT_GENERATED_FILE_READ: reads of config.xdg.configFile or config.home.file
  - CROSS_MODULE_CONFIG_READ: reads of config.modules.<other> outside the module's own namespace
"""

from __future__ import annotations

import ctypes
import json
import os
import sys
from pathlib import Path

from tree_sitter import Language, Parser


def load_nix_language() -> Language:
    grammar_path = os.environ.get("TREE_SITTER_NIX_GRAMMAR")
    if not grammar_path:
        raise RuntimeError(
            "TREE_SITTER_NIX_GRAMMAR not set; run inside `nix develop -c ...`"
        )
    lib = ctypes.CDLL(grammar_path)
    lib.tree_sitter_nix.restype = ctypes.c_void_p
    return Language(lib.tree_sitter_nix())


def extract_attrpath(node, source: bytes) -> list[str]:
    parts: list[str] = []
    for child in node.children:
        if child.type in ("identifier", "string_expression"):
            parts.append(source[child.start_byte : child.end_byte].decode("utf-8"))
    return parts


def check_file(
    path: Path, parser: Parser, own_namespace: str | None = None
) -> list[dict]:
    source = path.read_bytes()
    tree = parser.parse(source)
    violations: list[dict] = []

    def walk(node) -> None:
        if node.type == "select_expression":
            expr = node.child_by_field_name("expression")
            attrpath = node.child_by_field_name("attrpath")
            if expr is not None and attrpath is not None:
                root = source[expr.start_byte : expr.end_byte].decode("utf-8")
                if root == "config":
                    parts = extract_attrpath(attrpath, source)
                    line = node.start_point[0] + 1
                    if (
                        len(parts) >= 2
                        and parts[0] == "xdg"
                        and parts[1] == "configFile"
                    ):
                        violations.append(
                            {
                                "file": str(path),
                                "line": line,
                                "rule": "IMPLICIT_GENERATED_FILE_READ",
                                "message": f"Reads generated file config.{'.'.join(parts)}; use a neutral helper or explicit option instead.",
                            }
                        )
                    elif len(parts) >= 2 and parts[0] == "home" and parts[1] == "file":
                        violations.append(
                            {
                                "file": str(path),
                                "line": line,
                                "rule": "IMPLICIT_GENERATED_FILE_READ",
                                "message": f"Reads generated file config.{'.'.join(parts)}; use a neutral helper or explicit option instead.",
                            }
                        )
                    elif own_namespace and len(parts) >= 2 and parts[0] == "modules":
                        full = ".".join(parts)
                        if not full.startswith(own_namespace):
                            violations.append(
                                {
                                    "file": str(path),
                                    "line": line,
                                    "rule": "CROSS_MODULE_CONFIG_READ",
                                    "message": f"Reads config.{full} outside own namespace '{own_namespace}'.",
                                }
                            )
        for child in node.children:
            walk(child)

    walk(tree.root_node)
    return violations


def main(argv: list[str]) -> int:
    parser = Parser(load_nix_language())
    results = []
    for arg in argv[1:]:
        if "::" in arg:
            file_str, ns = arg.split("::", 1)
        else:
            file_str, ns = arg, None
        path = Path(file_str)
        violations = check_file(path, parser, ns)
        results.append(
            {"file": str(path), "ok": len(violations) == 0, "violations": violations}
        )
    print(json.dumps(results, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
