"""Positive/negative contract and pinned parser/RE2 feasibility tests for nix-dsm.1."""

from __future__ import annotations

import ctypes
import json
import os
from pathlib import Path

import jsonschema
import pytest
import re2
import tree_sitter
from flake_release_updater import (
    Annotation,
    AnnotationKind,
    ByteSpan,
    ContractViolationError,
    DeclarationForm,
    ErrorCode,
    GitHubRefInfo,
    InputClassification,
    InputRecord,
    InventoryReport,
    LockCorroboration,
    LockCorroborationStatus,
    PlanEntry,
    PlanMode,
    PlanReport,
    PlanStatus,
    PlanSummary,
    ReleaseCandidate,
    validate_inventory,
    validate_plan,
)
from referencing import Registry, Resource

ROOT = Path(__file__).resolve().parents[1]
SCHEMAS_DIR = ROOT / "schemas"


def _load_schema(name: str) -> dict:
    return json.loads((SCHEMAS_DIR / name).read_text(encoding="utf-8"))


def _schema_registry() -> Registry:
    resources = []
    for path in SCHEMAS_DIR.glob("*.schema.json"):
        schema = json.loads(path.read_text(encoding="utf-8"))
        resources.append((schema["$id"], Resource.from_contents(schema)))
        resources.append((path.name, Resource.from_contents(schema)))
    return Registry().with_resources(resources)


def _validator(name: str) -> jsonschema.Draft202012Validator:
    return jsonschema.Draft202012Validator(
        _load_schema(name), registry=_schema_registry()
    )


def test_inventory_schema_and_invariants_valid_fixture() -> None:
    report = InventoryReport(
        flake_path="/repo/flake.nix",
        flake_sha256="a" * 64,
        inputs=[
            InputRecord(
                name="pi",
                declaration_form=DeclarationForm.NESTED,
                is_flake=True,
                url_literal="github:earendil-works/pi/v1.7.0",
                binding_span=ByteSpan(
                    start_byte=5, end_byte=80, start_line=2, start_col=5
                ),
                url_span=ByteSpan(
                    start_byte=18, end_byte=51, start_line=3, start_col=11
                ),
                ref_span=ByteSpan(
                    start_byte=44, end_byte=50, start_line=3, start_col=37
                ),
                github=GitHubRefInfo(
                    owner="earendil-works",
                    repo="pi",
                    ref="v1.7.0",
                    query=None,
                    subdir=None,
                ),
                classification=InputClassification.CANDIDATE_SEMVER,
                annotation=None,
                lock_corroboration=LockCorroboration(
                    status=LockCorroborationStatus.MATCHED,
                    locked_rev="fb0fe823539f6d04850f6e34748c01f01f212e1f",
                    original_owner="earendil-works",
                    original_repo="pi",
                    original_ref="v1.7.0",
                ),
            ),
            InputRecord(
                name="custom-tool",
                declaration_form=DeclarationForm.DOTTED,
                is_flake=False,
                url_literal="github:example/tool/release-1.2.3?dir=nix",
                binding_span=ByteSpan(
                    start_byte=90, end_byte=150, start_line=6, start_col=5
                ),
                url_span=ByteSpan(
                    start_byte=105, end_byte=148, start_line=6, start_col=20
                ),
                ref_span=ByteSpan(
                    start_byte=126, end_byte=139, start_line=6, start_col=41
                ),
                github=GitHubRefInfo(
                    owner="example",
                    repo="tool",
                    ref="release-1.2.3",
                    query="dir=nix",
                    subdir="nix",
                ),
                classification=InputClassification.CANDIDATE_CUSTOM_REGEX,
                annotation=Annotation(
                    kind=AnnotationKind.VERSION_REGEX,
                    pattern=r"^release-(?<version>[0-9]+\.[0-9]+\.[0-9]+)$",
                    line=5,
                ),
                lock_corroboration=LockCorroboration(
                    status=LockCorroborationStatus.MISSING_NODE,
                ),
            ),
        ],
    )
    validate_inventory(report)
    _validator("inventory.schema.json").validate(report.to_dict())


def test_inventory_rejects_invalid_classification_and_annotation_combinations() -> None:
    bad_skip = InventoryReport(
        flake_path="/repo/flake.nix",
        flake_sha256="a" * 64,
        inputs=[
            InputRecord(
                name="pi",
                declaration_form=DeclarationForm.DOTTED,
                is_flake=True,
                url_literal="github:earendil-works/pi/v1.7.0",
                binding_span=ByteSpan(
                    start_byte=0, end_byte=40, start_line=1, start_col=1
                ),
                url_span=ByteSpan(
                    start_byte=10, end_byte=39, start_line=1, start_col=11
                ),
                classification=InputClassification.SKIPPED_BY_ANNOTATION,
                annotation=Annotation(kind=AnnotationKind.SKIP, line=1, pattern="^v1$"),
                lock_corroboration=LockCorroboration(
                    status=LockCorroborationStatus.MATCHED
                ),
            )
        ],
    )
    with pytest.raises(ContractViolationError):
        validate_inventory(bad_skip)
    with pytest.raises(jsonschema.ValidationError):
        _validator("inventory.schema.json").validate(bad_skip.to_dict())

    missing_github = InventoryReport(
        flake_path="/repo/flake.nix",
        flake_sha256="a" * 64,
        inputs=[
            InputRecord(
                name="pi",
                declaration_form=DeclarationForm.DOTTED,
                is_flake=True,
                url_literal="github:earendil-works/pi/v1.7.0",
                binding_span=ByteSpan(
                    start_byte=0, end_byte=40, start_line=1, start_col=1
                ),
                url_span=ByteSpan(
                    start_byte=10, end_byte=39, start_line=1, start_col=11
                ),
                classification=InputClassification.CANDIDATE_SEMVER,
                lock_corroboration=LockCorroboration(
                    status=LockCorroborationStatus.MATCHED
                ),
            )
        ],
    )
    with pytest.raises(ContractViolationError):
        validate_inventory(missing_github)
    with pytest.raises(jsonschema.ValidationError):
        _validator("inventory.schema.json").validate(missing_github.to_dict())


def test_plan_schema_and_invariants_valid_fixture() -> None:
    plan = PlanReport(
        mode=PlanMode.PLAN,
        flake_path="/repo/flake.nix",
        flake_sha256="b" * 64,
        summary=PlanSummary(total=2, updates=1, up_to_date=0, skipped=1, errors=0),
        entries=[
            PlanEntry(
                input_name="pi",
                status=PlanStatus.UPDATE_PLANNED,
                current_ref="v1.7.0",
                target_ref="v1.8.0",
                reason="higher stable GitHub release available",
                selected_candidate=ReleaseCandidate(
                    tag_name="v1.8.0",
                    version="1.8.0",
                    major=1,
                    minor=8,
                    patch=0,
                    build_metadata=None,
                    release_id=12345,
                    html_url="https://github.com/earendil-works/pi/releases/tag/v1.8.0",
                    published_at="2026-12-01T00:00:00Z",
                ),
                edit_span=ByteSpan(
                    start_byte=36, end_byte=42, start_line=3, start_col=37
                ),
            ),
            PlanEntry(
                input_name="pinned-tool",
                status=PlanStatus.SKIPPED_BY_ANNOTATION,
                current_ref="v1.0.0",
                target_ref=None,
                reason="explicit # nix-update: skip annotation",
            ),
        ],
        errors=[],
    )
    validate_plan(plan)
    _validator("plan.schema.json").validate(plan.to_dict())


def test_plan_rejects_contradictory_and_unsafe_entries() -> None:
    missing_span = PlanReport(
        mode=PlanMode.PLAN,
        flake_path="/repo/flake.nix",
        flake_sha256="b" * 64,
        summary=PlanSummary(total=1, updates=1, up_to_date=0, skipped=0, errors=0),
        entries=[
            PlanEntry(
                input_name="pi",
                status=PlanStatus.UPDATE_PLANNED,
                current_ref="v1.7.0",
                target_ref="v1.8.0",
                reason="missing edit_span",
            )
        ],
    )
    with pytest.raises(ContractViolationError):
        validate_plan(missing_span)
    with pytest.raises(jsonschema.ValidationError):
        _validator("plan.schema.json").validate(missing_span.to_dict())

    unsafe_target = PlanReport(
        mode=PlanMode.PLAN,
        flake_path="/repo/flake.nix",
        flake_sha256="b" * 64,
        summary=PlanSummary(total=1, updates=1, up_to_date=0, skipped=0, errors=0),
        entries=[
            PlanEntry(
                input_name="pi",
                status=PlanStatus.UPDATE_PLANNED,
                current_ref="v1.7.0",
                target_ref='v1.8.0"${evil}',
                reason="unsafe tag injection",
                selected_candidate=ReleaseCandidate(
                    tag_name='v1.8.0"${evil}',
                    version="1.8.0",
                    major=1,
                    minor=8,
                    patch=0,
                ),
                edit_span=ByteSpan(
                    start_byte=10, end_byte=16, start_line=1, start_col=11
                ),
            )
        ],
    )
    with pytest.raises(ContractViolationError):
        validate_plan(unsafe_target)
    with pytest.raises(jsonschema.ValidationError):
        _validator("plan.schema.json").validate(unsafe_target.to_dict())

    error_without_records = PlanReport(
        mode=PlanMode.PLAN,
        flake_path="/repo/flake.nix",
        flake_sha256="b" * 64,
        summary=PlanSummary(total=1, updates=0, up_to_date=0, skipped=0, errors=0),
        entries=[
            PlanEntry(
                input_name="pi",
                status=PlanStatus.ERROR,
                reason="api failed",
                error_code=ErrorCode.API_ERROR,
            )
        ],
        errors=[],
    )
    with pytest.raises(ContractViolationError):
        validate_plan(error_without_records)


def test_re2_named_version_group_feasibility() -> None:
    for pattern in (
        r"^release-(?<version>[0-9]+\.[0-9]+\.[0-9]+)$",
        r"^release-(?P<version>[0-9]+\.[0-9]+\.[0-9]+)$",
    ):
        match = re2.fullmatch(pattern, "release-1.2.3")
        assert match is not None
        assert match.group("version") == "1.2.3"
        assert re2.fullmatch(pattern, "release-1.2.3-rc.1") is None


def test_tree_sitter_nix_cst_comment_and_byte_slice_feasibility() -> None:
    grammar_path = os.environ.get("TREE_SITTER_NIX_GRAMMAR")
    assert grammar_path, (
        "TREE_SITTER_NIX_GRAMMAR env var must point to tree-sitter-nix parser"
    )
    lib = ctypes.CDLL(grammar_path)
    lib.tree_sitter_nix.restype = ctypes.c_void_p
    lang = tree_sitter.Language(lib.tree_sitter_nix())
    parser = tree_sitter.Parser(lang)

    sample = (
        b"{\n"
        b"  inputs = {\n"
        b"    # nix-update: skip\n"
        b'    pi.url = "github:earendil-works/pi/v1.7.0";\n'
        b"  };\n"
        b"}\n"
    )
    tree = parser.parse(sample)
    assert tree.root_node.type == "source_code"
    assert not tree.root_node.has_error

    comments = []
    strings = []

    def walk(node: tree_sitter.Node) -> None:
        if node.type == "comment":
            comments.append(sample[node.start_byte : node.end_byte].decode("utf-8"))
        elif node.type == "string_expression":
            strings.append((node.start_byte, node.end_byte))
        for child in node.children:
            walk(child)

    walk(tree.root_node)
    assert comments == ["# nix-update: skip"]
    assert len(strings) == 1
    start, end = strings[0]
    assert sample[start:end] == b'"github:earendil-works/pi/v1.7.0"'
