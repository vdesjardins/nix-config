"""End-to-end verification of the read-only, folder-scoped knowledge-base MCP server.

Verifies:
1. MCP stdio handshake and strictly read-only tool surface.
2. Retrieval (list, search, read, heading slice, citations) of approved notes under notes/.
3. Complete exclusion of private journals (journal/), hidden folders (.obsidian/, .git/),
   unapproved folders (templates/, vault root), path traversal, and escaping symlinks
   from both search indexes and direct reads.
4. Graceful handling when the vault directory does not yet exist.
"""

from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any

APPROVED_SENTINEL = "OBSIDIAN_GIT_SYNC_VERIFIED_TOKEN"
PRIVATE_SENTINEL = "PRIVATE_JOURNAL_SENTINEL_98765"
HIDDEN_SENTINEL = "HIDDEN_OBSIDIAN_SECRET_11111"
TEMPLATE_SENTINEL = "TEMPLATE_BODY_SENTINEL_22222"
ROOT_SENTINEL = "VAULT_ROOT_UNAPPROVED_33333"
OUTSIDE_SENTINEL = "OUTSIDE_VAULT_SECRET_44444"


def run_mcp(
    binary: str,
    vault: Path,
    requests: list[dict[str, Any]],
    allow_direct_writes: bool = False,
) -> dict[int, dict[str, Any]]:
    cmd = [
        binary,
        "--vault",
        str(vault),
        "--allow",
        "notes",
        "--private",
        "journal",
        "--allow-direct-writes" if allow_direct_writes else "--no-allow-direct-writes",
        "mcp",
    ]
    result = subprocess.run(
        cmd,
        input="".join(json.dumps(req) + "\n" for req in requests),
        text=True,
        capture_output=True,
        timeout=30,
        check=True,
    )
    responses: dict[int, dict[str, Any]] = {}
    for line in result.stdout.splitlines():
        if not line.strip():
            continue
        msg = json.loads(line)
        if msg.get("id") is not None:
            responses[msg["id"]] = msg
    return responses


def parse_tool_payload(resp: dict[str, Any]) -> tuple[bool, Any]:
    res = resp["result"]
    is_error = bool(res.get("isError", False))
    text = res["content"][0]["text"]
    if is_error:
        return True, text
    return False, json.loads(text)


def build_fixture_vault(base: Path) -> Path:
    vault = base / "vault"
    outside = base / "outside.md"
    outside.write_text(f"# Outside\n{OUTSIDE_SENTINEL}\n", encoding="utf-8")

    (vault / "notes" / "architecture").mkdir(parents=True)
    (vault / "notes" / "runbooks").mkdir(parents=True)
    (vault / "journal").mkdir(parents=True)
    (vault / ".obsidian").mkdir(parents=True)
    (vault / ".git").mkdir(parents=True)
    (vault / "templates").mkdir(parents=True)

    (vault / "notes" / "architecture" / "sync.md").write_text(
        "---\n"
        "title: Vault Sync Architecture\n"
        "tags: [obsidian, sync]\n"
        "aliases: [sync-design]\n"
        "---\n"
        "# Vault Sync Architecture\n"
        "\n"
        f"Sync uses private Git with {APPROVED_SENTINEL}.\n"
        "\n"
        "## Conflict Resolution\n"
        "\n"
        "Stage resolved files in Source Control view and run Commit-and-sync.\n"
        "See also [[deploy]] for runbook steps #git-workflow.\n",
        encoding="utf-8",
    )

    (vault / "notes" / "runbooks" / "deploy.md").write_text(
        "# Deploy Runbook\n\nVerify backups before cutover.\n",
        encoding="utf-8",
    )

    (vault / "journal" / "2026-12-20.md").write_text(
        "---\n"
        "tags: [private-diary]\n"
        "---\n"
        f"- Personal reflection containing {PRIVATE_SENTINEL} #private-diary\n",
        encoding="utf-8",
    )

    (vault / ".obsidian" / "secret.md").write_text(
        f"# Hidden\n{HIDDEN_SENTINEL}\n", encoding="utf-8"
    )
    (vault / ".git" / "hidden.md").write_text(
        f"# Git Hidden\n{HIDDEN_SENTINEL}\n", encoding="utf-8"
    )
    (vault / "templates" / "daily.md").write_text(
        f"- {TEMPLATE_SENTINEL}\n", encoding="utf-8"
    )
    (vault / "root-note.md").write_text(
        f"# Root Note\n{ROOT_SENTINEL}\n", encoding="utf-8"
    )

    # Symlink escape attempts inside the approved folder.
    os.symlink("../journal/2026-12-20.md", vault / "notes" / "escape-to-journal.md")
    os.symlink("../journal", vault / "notes" / "escape-dir")
    os.symlink(str(outside), vault / "notes" / "escape-outside.md")
    return vault


def test_mcp_full(binary: str) -> None:
    with tempfile.TemporaryDirectory() as tmp:
        vault = build_fixture_vault(Path(tmp))

        requests: list[dict[str, Any]] = [
            {
                "jsonrpc": "2.0",
                "id": 1,
                "method": "initialize",
                "params": {
                    "protocolVersion": "2025-06-18",
                    "capabilities": {},
                    "clientInfo": {"name": "nix-test", "version": "1"},
                },
            },
            {"jsonrpc": "2.0", "method": "notifications/initialized"},
            {"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}},
            {
                "jsonrpc": "2.0",
                "id": 3,
                "method": "tools/call",
                "params": {"name": "kb_scope", "arguments": {}},
            },
            {
                "jsonrpc": "2.0",
                "id": 4,
                "method": "tools/call",
                "params": {"name": "list_notes", "arguments": {}},
            },
            {
                "jsonrpc": "2.0",
                "id": 5,
                "method": "tools/call",
                "params": {
                    "name": "search_notes",
                    "arguments": {"query": APPROVED_SENTINEL},
                },
            },
            {
                "jsonrpc": "2.0",
                "id": 6,
                "method": "tools/call",
                "params": {
                    "name": "read_note",
                    "arguments": {
                        "path": "notes/architecture/sync.md",
                        "heading": "Conflict Resolution",
                    },
                },
            },
            # Private & unapproved search checks (must return 0 hits).
            {
                "jsonrpc": "2.0",
                "id": 7,
                "method": "tools/call",
                "params": {
                    "name": "search_notes",
                    "arguments": {"query": PRIVATE_SENTINEL},
                },
            },
            {
                "jsonrpc": "2.0",
                "id": 8,
                "method": "tools/call",
                "params": {
                    "name": "search_notes",
                    "arguments": {"query": "private-diary", "tag": "private-diary"},
                },
            },
            {
                "jsonrpc": "2.0",
                "id": 9,
                "method": "tools/call",
                "params": {
                    "name": "search_notes",
                    "arguments": {"query": HIDDEN_SENTINEL},
                },
            },
            {
                "jsonrpc": "2.0",
                "id": 10,
                "method": "tools/call",
                "params": {
                    "name": "search_notes",
                    "arguments": {"query": TEMPLATE_SENTINEL},
                },
            },
            {
                "jsonrpc": "2.0",
                "id": 11,
                "method": "tools/call",
                "params": {
                    "name": "search_notes",
                    "arguments": {"query": ROOT_SENTINEL},
                },
            },
            {
                "jsonrpc": "2.0",
                "id": 12,
                "method": "tools/call",
                "params": {
                    "name": "search_notes",
                    "arguments": {"query": OUTSIDE_SENTINEL},
                },
            },
            # Direct read rejection checks.
            {
                "jsonrpc": "2.0",
                "id": 13,
                "method": "tools/call",
                "params": {
                    "name": "read_note",
                    "arguments": {"path": "journal/2026-12-20.md"},
                },
            },
            {
                "jsonrpc": "2.0",
                "id": 14,
                "method": "tools/call",
                "params": {
                    "name": "read_note",
                    "arguments": {"path": "notes/../journal/2026-12-20.md"},
                },
            },
            {
                "jsonrpc": "2.0",
                "id": 15,
                "method": "tools/call",
                "params": {
                    "name": "read_note",
                    "arguments": {"path": "notes/escape-to-journal.md"},
                },
            },
            {
                "jsonrpc": "2.0",
                "id": 16,
                "method": "tools/call",
                "params": {
                    "name": "read_note",
                    "arguments": {"path": "notes/escape-dir/2026-12-20.md"},
                },
            },
            {
                "jsonrpc": "2.0",
                "id": 17,
                "method": "tools/call",
                "params": {
                    "name": "read_note",
                    "arguments": {"path": "notes/escape-outside.md"},
                },
            },
            {
                "jsonrpc": "2.0",
                "id": 18,
                "method": "tools/call",
                "params": {
                    "name": "read_note",
                    "arguments": {"path": ".obsidian/secret.md"},
                },
            },
            {
                "jsonrpc": "2.0",
                "id": 19,
                "method": "tools/call",
                "params": {
                    "name": "read_note",
                    "arguments": {"path": "templates/daily.md"},
                },
            },
            {
                "jsonrpc": "2.0",
                "id": 20,
                "method": "tools/call",
                "params": {"name": "read_note", "arguments": {"path": "root-note.md"}},
            },
            {
                "jsonrpc": "2.0",
                "id": 21,
                "method": "tools/call",
                "params": {"name": "list_notes", "arguments": {"folder": "journal"}},
            },
        ]

        responses = run_mcp(binary, vault, requests)

        # 1. Handshake & read-only tools.
        server_info = responses[1]["result"]["serverInfo"]
        assert server_info["name"] == "knowledge-base", server_info
        tools = responses[2]["result"]["tools"]
        tool_names = {t["name"] for t in tools}
        assert tool_names == {"kb_scope", "list_notes", "search_notes", "read_note"}, (
            tool_names
        )
        for tool in tools:
            ann = tool.get("annotations", {})
            assert ann.get("readOnlyHint") is True, tool
            assert ann.get("destructiveHint") is False, tool

        # 2. Scope & index contents: ONLY the 2 approved notes.
        is_err, scope = parse_tool_payload(responses[3])
        assert not is_err, scope
        assert scope["mode"] == "read-only", scope
        assert scope["direct_writes_enabled"] is False, scope
        assert scope["writable_paths"] == [], scope
        assert scope["allowed_folders"] == ["notes"], scope
        assert scope["private_folders"] == ["journal"], scope
        assert scope["indexed_note_count"] == 2, scope
        assert scope["indexed_paths"] == [
            "notes/architecture/sync.md",
            "notes/runbooks/deploy.md",
        ], scope

        # 3. Listing returns only approved notes.
        is_err, listed = parse_tool_payload(responses[4])
        assert not is_err, listed
        assert [n["path"] for n in listed["notes"]] == [
            "notes/architecture/sync.md",
            "notes/runbooks/deploy.md",
        ], listed

        # 4. Search retrieves approved note with citation.
        is_err, found = parse_tool_payload(responses[5])
        assert not is_err, found
        assert found["total"] == 1, found
        hit = found["results"][0]
        assert hit["path"] == "notes/architecture/sync.md", hit
        assert hit["citation"].startswith(
            "notes/architecture/sync.md#Vault Sync Architecture"
        ), hit

        # 5. Read approved note by heading slice with citation.
        is_err, note = parse_tool_payload(responses[6])
        assert not is_err, note
        assert note["citation"] == "notes/architecture/sync.md#Conflict Resolution", (
            note
        )
        assert "Commit-and-sync" in note["content"], note
        assert "git-workflow" in note["tags"], note

        # 6. Private, hidden, template, root, and symlinked notes are absent from search index.
        for req_id in (7, 8, 9, 10, 11, 12):
            is_err, res = parse_tool_payload(responses[req_id])
            assert not is_err, (req_id, res)
            assert res["total"] == 0, (req_id, res)

        # 7. Direct reads and folder listing of private/traversal/symlink/unapproved paths fail closed.
        for req_id in (13, 14, 15, 16, 17, 18, 19, 20, 21):
            is_err, msg = parse_tool_payload(responses[req_id])
            assert is_err, (req_id, msg)
            assert PRIVATE_SENTINEL not in msg, (req_id, msg)
            assert OUTSIDE_SENTINEL not in msg, (req_id, msg)


def test_missing_vault_graceful(binary: str) -> None:
    with tempfile.TemporaryDirectory() as tmp:
        missing = Path(tmp) / "does-not-exist"
        responses = run_mcp(
            binary,
            missing,
            [
                {
                    "jsonrpc": "2.0",
                    "id": 1,
                    "method": "tools/call",
                    "params": {"name": "kb_scope", "arguments": {}},
                }
            ],
        )
        is_err, scope = parse_tool_payload(responses[1])
        assert not is_err, scope
        assert scope["vault_exists"] is False, scope
        assert scope["indexed_note_count"] == 0, scope


def test_direct_writes_scope(binary: str) -> None:
    with tempfile.TemporaryDirectory() as tmp:
        vault = build_fixture_vault(Path(tmp))
        responses = run_mcp(
            binary,
            vault,
            [
                {
                    "jsonrpc": "2.0",
                    "id": 1,
                    "method": "tools/call",
                    "params": {"name": "kb_scope", "arguments": {}},
                }
            ],
            allow_direct_writes=True,
        )
        is_err, scope = parse_tool_payload(responses[1])
        assert not is_err, scope
        assert scope["direct_writes_enabled"] is True, scope
        assert scope["writable_paths"] == [str(vault / "notes")], scope
        assert all("journal" not in p for p in scope["writable_paths"]), scope


def main() -> int:
    binary = sys.argv[1]
    test_mcp_full(binary)
    test_missing_vault_graceful(binary)
    test_direct_writes_scope(binary)
    print("Knowledge base MCP scoping, retrieval, and privacy exclusion tests passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
