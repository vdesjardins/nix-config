"""Offline fixture and adversarial tests for adjacent `# nix-update:` annotations (nix-dsm.3)."""

from __future__ import annotations

import json
import time
from pathlib import Path

import jsonschema
import pytest
from flake_release_updater import (
    AnnotationKind,
    ContractViolationError,
    ErrorCode,
    InputClassification,
    validate_inventory,
)
from flake_release_updater.annotations import (
    MAX_REGEX_LENGTH,
    apply_annotations,
    compile_version_regex,
    parse_strict_stable_semver,
)
from flake_release_updater.discovery import discover_flake_source
from referencing import Registry, Resource

ROOT = Path(__file__).resolve().parents[1]
SCHEMAS_DIR = ROOT / "schemas"


def _inventory_validator() -> jsonschema.Draft202012Validator:
    resources = []
    for path in SCHEMAS_DIR.glob("*.schema.json"):
        schema = json.loads(path.read_text(encoding="utf-8"))
        resources.append((schema["$id"], Resource.from_contents(schema)))
        resources.append((path.name, Resource.from_contents(schema)))
    registry = Registry().with_resources(resources)
    schema = json.loads(
        (SCHEMAS_DIR / "inventory.schema.json").read_text(encoding="utf-8")
    )
    return jsonschema.Draft202012Validator(schema, registry=registry)


def _discover_and_annotate(source: bytes):
    report = discover_flake_source(source, flake_path="flake.nix")
    annotated = apply_annotations(report, source)
    validate_inventory(annotated)
    _inventory_validator().validate(annotated.to_dict())
    return annotated


def test_positive_association_dotted_nested_inline_and_preceding_blocks() -> None:
    source = b"""{
  inputs = {
    # Regular comment above directive
    # nix-update: skip
    dotted-skip.url = "github:example/a/v1.2.3";

    inline-skip.url = "github:example/b/v2.0.0"; # nix-update: skip

    # nix-update: version-regex=^release-(?<version>[0-9]+\\.[0-9]+\\.[0-9]+)$
    nested-outer = {
      url = "github:example/c/release-1.4.2";
      flake = false;
    };

    nested-inner = {
      # Explanation comment
      # nix-update: version-regex=^pkg-(?:v)?(?P<version>[0-9]+\\.[0-9]+\\.[0-9]+(?:\\+[0-9A-Za-z.-]+)?)$
      url = "github:example/d/pkg-v3.2.1+build.7";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nested-inline-url = {
      url = "github:example/e/v1.0.0"; # nix-update: skip
    };

    oneline-nested = { url = "github:example/f/v1.0.0"; }; # nix-update: skip

    /* # nix-update: skip */
    block-comment-ignored.url = "github:example/g/v1.0.0";
  };

  # nix-update: skip
  inputs.top-dotted.url = "github:example/h/v5.0.0";

  outputs = { self, ... }: {
    # nix-update: bogus-in-outputs-is-ignored
  };
}
"""
    report = _discover_and_annotate(source)
    assert report.errors == []

    by_name = {item.name: item for item in report.inputs}

    assert (
        by_name["dotted-skip"].classification
        == InputClassification.SKIPPED_BY_ANNOTATION
    )
    assert by_name["dotted-skip"].annotation is not None
    assert by_name["dotted-skip"].annotation.kind == AnnotationKind.SKIP
    assert by_name["dotted-skip"].annotation.pattern is None

    assert (
        by_name["inline-skip"].classification
        == InputClassification.SKIPPED_BY_ANNOTATION
    )
    assert by_name["inline-skip"].annotation is not None
    assert by_name["inline-skip"].annotation.kind == AnnotationKind.SKIP

    assert (
        by_name["nested-outer"].classification
        == InputClassification.CANDIDATE_CUSTOM_REGEX
    )
    assert by_name["nested-outer"].annotation is not None
    assert by_name["nested-outer"].annotation.kind == AnnotationKind.VERSION_REGEX
    assert (
        by_name["nested-outer"].annotation.pattern
        == r"^release-(?<version>[0-9]+\.[0-9]+\.[0-9]+)$"
    )
    # Verify ref_span still slices exact current ref without touching comments.
    ref_span = by_name["nested-outer"].ref_span
    assert ref_span is not None
    assert source[ref_span.start_byte : ref_span.end_byte] == b"release-1.4.2"

    assert (
        by_name["nested-inner"].classification
        == InputClassification.CANDIDATE_CUSTOM_REGEX
    )
    assert by_name["nested-inner"].annotation is not None
    assert by_name["nested-inner"].annotation.kind == AnnotationKind.VERSION_REGEX

    assert (
        by_name["nested-inline-url"].classification
        == InputClassification.SKIPPED_BY_ANNOTATION
    )
    assert (
        by_name["oneline-nested"].classification
        == InputClassification.SKIPPED_BY_ANNOTATION
    )
    assert (
        by_name["top-dotted"].classification
        == InputClassification.SKIPPED_BY_ANNOTATION
    )

    # Block comments are not supported for directives.
    assert (
        by_name["block-comment-ignored"].classification
        == InputClassification.CANDIDATE_SEMVER
    )
    assert by_name["block-comment-ignored"].annotation is None


def test_skip_precedence_over_all_other_classifications() -> None:
    source = b"""{
  inputs = {
    # nix-update: skip
    commit-pin.url = "github:example/a/0123456789abcdef0123456789abcdef01234567";
    # nix-update: skip
    no-ref.url = "github:example/b";
    # nix-update: skip
    dyn.url = "github:example/c/${ver}";
    # nix-update: skip
    tarball.url = "https://example.com/archive.tar.gz";
  };
}
"""
    report = _discover_and_annotate(source)
    assert report.errors == []
    for item in report.inputs:
        assert item.classification == InputClassification.SKIPPED_BY_ANNOTATION
        assert item.annotation is not None
        assert item.annotation.kind == AnnotationKind.SKIP


def test_trailing_comment_never_starts_preceding_block_for_next_input() -> None:
    source = b"""{
  inputs = {
    first.url = "github:example/a/v1.0.0"; # nix-update: skip
    second.url = "github:example/b/v2.0.0";
  };
}
"""
    report = _discover_and_annotate(source)
    assert report.errors == []
    by_name = {item.name: item for item in report.inputs}
    assert by_name["first"].classification == InputClassification.SKIPPED_BY_ANNOTATION
    assert by_name["second"].classification == InputClassification.CANDIDATE_SEMVER
    assert by_name["second"].annotation is None


@pytest.mark.parametrize(
    ("fixture", "expected_substring"),
    [
        (
            b"""{
  inputs = {
    # nix-update:
    a.url = "github:example/a/v1.0.0";
  };
}
""",
            "empty",
        ),
        (
            b"""{
  inputs = {
    # nix-update: foo=bar
    a.url = "github:example/a/v1.0.0";
  };
}
""",
            "unknown or malformed",
        ),
        (
            b"""{
  inputs = {
    # nix-update: SKIP
    a.url = "github:example/a/v1.0.0";
  };
}
""",
            "unknown or malformed",
        ),
        (
            b"""{
  inputs = {
    # nix-update: skip
    # nix-update: skip
    a.url = "github:example/a/v1.0.0";
  };
}
""",
            "multiple",
        ),
        (
            b"""{
  inputs = {
    # nix-update: skip
    a = {
      # nix-update: version-regex=^v(?<version>[0-9]+\\.[0-9]+\\.[0-9]+)$
      url = "github:example/a/v1.0.0";
    };
  };
}
""",
            "multiple",
        ),
        (
            b"""{
  inputs = {
    # nix-update: skip

    a.url = "github:example/a/v1.0.0";
  };
}
""",
            "orphaned",
        ),
        (
            b"""{
  inputs = {
    a = {
      url = "github:example/a/v1.0.0";
    }; # nix-update: skip
  };
}
""",
            "orphaned",
        ),
        (
            b"""{
  inputs = {
    a = {
      url = "github:example/a/v1.0.0";
      # nix-update: skip
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };
}
""",
            "follows",
        ),
        (
            b"""{
  inputs = {
    a.url = "github:example/a/v1.0.0";
    a.inputs.nixpkgs.follows = "nixpkgs"; # nix-update: skip
  };
}
""",
            "follows",
        ),
        (
            b"""{
  inputs = {
    a.url = "github:example/a/v1.0.0"; b.url = "github:example/b/v2.0.0"; # nix-update: skip
  };
}
""",
            "ambiguous",
        ),
    ],
)
def test_malformed_orphaned_ambiguous_duplicate_and_follows_directives_fail_closed(
    fixture: bytes, expected_substring: str
) -> None:
    report = _discover_and_annotate(fixture)
    assert len(report.errors) >= 1
    assert any(
        err.code == ErrorCode.ANNOTATION_ERROR
        and err.line is not None
        and expected_substring in err.message
        for err in report.errors
    )


def test_version_regex_validation_and_current_ref_mismatch_fail_closed() -> None:
    source = b"""{
  inputs = {
    # nix-update: version-regex=^release-(?<version>[0-9]+\\.[0-9]+\\.[0-9]+)$
    mismatch.url = "github:example/a/v1.0.0";

    # nix-update: version-regex=^pre-(?<version>[0-9]+\\.[0-9]+\\.[0-9]+-rc\\.[0-9]+)$
    prerelease-capture.url = "github:example/b/pre-1.0.0-rc.1";

    # nix-update: version-regex=^v(?<version>[0-9]+\\.[0-9]+\\.[0-9]+)$
    no-ref-regex.url = "github:example/c";
  };
}
"""
    report = _discover_and_annotate(source)
    assert len(report.errors) == 3
    by_input = {err.input_name: err for err in report.errors}
    assert set(by_input.keys()) == {"mismatch", "prerelease-capture", "no-ref-regex"}
    for err in by_input.values():
        assert err.code == ErrorCode.ANNOTATION_ERROR
        assert err.line is not None


def test_compile_version_regex_rules_and_bounded_re2_execution() -> None:
    compiled = compile_version_regex(r"^release-(?<version>[0-9]+\.[0-9]+\.[0-9]+)$")
    parsed = compiled.match_tag("release-1.2.3")
    assert parsed is not None
    assert (parsed.major, parsed.minor, parsed.patch, parsed.version) == (
        1,
        2,
        3,
        "1.2.3",
    )

    # Full-match required (extra prefix/suffix must not match).
    assert compiled.match_tag("xrelease-1.2.3") is None
    assert compiled.match_tag("release-1.2.3-rc.1") is None
    assert compiled.match_tag("release-01.2.3") is None

    # Reject empty, >256 chars, invalid RE2, backreferences, missing/extra/duplicate named groups.
    with pytest.raises(ValueError, match="empty"):
        compile_version_regex("")
    with pytest.raises(ValueError, match="exceeds maximum"):
        compile_version_regex("a" * (MAX_REGEX_LENGTH + 1))
    with pytest.raises(ValueError, match="invalid RE2"):
        compile_version_regex(r"^([0-9]+")
    with pytest.raises(ValueError, match="invalid RE2"):
        compile_version_regex(r"^(?<version>[0-9]+\.[0-9]+\.[0-9]+)-\1$")
    with pytest.raises(ValueError, match="named capture group 'version'"):
        compile_version_regex(r"^release-([0-9]+\.[0-9]+\.[0-9]+)$")
    with pytest.raises(ValueError, match="extra named groups"):
        compile_version_regex(
            r"^(?<prefix>release)-(?<version>[0-9]+\.[0-9]+\.[0-9]+)$"
        )
    with pytest.raises(ValueError, match="exactly once"):
        compile_version_regex(
            r"^(?<version>[0-9]+\.[0-9]+\.[0-9]+)-(?<version>[0-9]+\.[0-9]+\.[0-9]+)$"
        )

    # Bounded linear-time execution on catastrophic backtracking pattern.
    evil = compile_version_regex(r"^(a+)+-(?<version>[0-9]+\.[0-9]+\.[0-9]+)$")
    start = time.monotonic()
    assert evil.match_tag("a" * 5000 + "-1.2.3!") is None
    elapsed = time.monotonic() - start
    assert elapsed < 0.5


def test_parse_strict_stable_semver() -> None:
    assert parse_strict_stable_semver("1.2.3") is not None
    assert parse_strict_stable_semver("0.0.0+build.1") is not None
    assert parse_strict_stable_semver("v1.2.3", allow_v_prefix=False) is None
    assert parse_strict_stable_semver("v1.2.3", allow_v_prefix=True) is not None
    assert parse_strict_stable_semver("1.2.3-rc.1") is None
    assert parse_strict_stable_semver("01.2.3") is None
    # Overly large numeric components exceeding Python's int conversion limit return None cleanly.
    assert parse_strict_stable_semver("1" * 4301 + ".0.0") is None


def test_same_line_intervening_follows_or_metadata_binding_fails_closed() -> None:
    follows_source = b"""{
  inputs = {
    a.url = "github:o/a/v1.2.3"; a.inputs.dep.follows = "dep"; # nix-update: skip
  };
}
"""
    report = _discover_and_annotate(follows_source)
    assert len(report.errors) == 1
    assert report.errors[0].code == ErrorCode.ANNOTATION_ERROR
    assert report.errors[0].input_name == "a"
    assert report.errors[0].line == 3
    assert "follows" in report.errors[0].message
    assert report.inputs[0].classification == InputClassification.CANDIDATE_SEMVER
    assert report.inputs[0].annotation is None

    flake_meta_source = b"""{
  inputs = {
    a.url = "github:o/a/v1.2.3"; a.flake = false; # nix-update: skip
  };
}
"""
    meta_report = _discover_and_annotate(flake_meta_source)
    assert len(meta_report.errors) == 1
    assert meta_report.errors[0].code == ErrorCode.ANNOTATION_ERROR
    assert meta_report.inputs[0].classification == InputClassification.CANDIDATE_SEMVER
    assert meta_report.inputs[0].annotation is None


def test_re2_quoted_and_posix_class_duplicate_group_detection() -> None:
    # \Q[\E is a literal '[', so the second (?P<version>...) is a real duplicate group.
    with pytest.raises(ValueError, match="exactly once"):
        compile_version_regex(r"^(?<version>1\.2\.3)(?:\Q[\E(?P<version>x))?$")

    # \Q(?<version>\E is literal text, so only one real version group exists.
    compiled = compile_version_regex(r"^\Q(?<version>\E(?P<version>1\.2\.3)$")
    parsed = compiled.match_tag("(?<version>1.2.3")
    assert parsed is not None
    assert parsed.version == "1.2.3"

    # POSIX character class [:digit:] inside [...] does not prematurely close the class.
    posix_compiled = compile_version_regex(
        r"^[[:alpha:]-(?<version>]+-(?<version>[0-9]+\.[0-9]+\.[0-9]+)$"
    )
    assert posix_compiled.match_tag("rel-1.2.3") is not None


def test_multiline_url_declaration_uses_owning_binding_span() -> None:
    valid_multiline = b"""{
  inputs = {
    a = {
      # nix-update: skip
      url =
        "github:o/a/v1.2.3";
    };
  };
}
"""
    valid_report = _discover_and_annotate(valid_multiline)
    assert valid_report.errors == []
    assert (
        valid_report.inputs[0].classification
        == InputClassification.SKIPPED_BY_ANNOTATION
    )

    inside_assignment = b"""{
  inputs = {
    a = {
      url =
        # nix-update: skip
        "github:o/a/v1.2.3";
    };
  };
}
"""
    inside_report = _discover_and_annotate(inside_assignment)
    assert len(inside_report.errors) == 1
    assert inside_report.errors[0].code == ErrorCode.ANNOTATION_ERROR
    assert inside_report.inputs[0].annotation is None

    before_semicolon = b"""{
  inputs = {
    a = {
      url =
        "github:o/a/v1.2.3" # nix-update: skip
      ;
    };
  };
}
"""
    semi_report = _discover_and_annotate(before_semicolon)
    assert len(semi_report.errors) == 1
    assert semi_report.errors[0].code == ErrorCode.ANNOTATION_ERROR
    assert semi_report.inputs[0].annotation is None


def test_unrelated_root_comment_above_outputs_is_ignored() -> None:
    source = b"""{
  inputs.a.url = "github:o/a/v1.2.3";
  # nix-update: unrelated
  outputs = _: { };
}
"""
    report = _discover_and_annotate(source)
    assert report.errors == []
    assert report.inputs[0].classification == InputClassification.CANDIDATE_SEMVER


def test_apply_annotations_rejects_mismatched_source_sha256() -> None:
    source_a = b'{ inputs.a.url = "github:o/a/v1.2.3"; }'
    source_b = b'{ inputs.b.url = "github:o/b/v1.2.3"; # nix-update: skip\n}'
    report = discover_flake_source(source_a, flake_path="flake.nix")
    with pytest.raises(ContractViolationError, match="SHA-256"):
        apply_annotations(report, source_b)


def test_quoted_follows_name_not_mislabeled_and_malformed_on_commit_pin_and_utf8() -> (
    None
):
    source = """{
  inputs = {
    "a.follows".url = "github:o/a/v1.0.0";
    "a.follows".flake = false; # nix-update: skip

    # nix-update: bogus
    pin.url = "github:o/p/0123456789abcdef0123456789abcdef01234567";

    "héllo-🚀".url = "github:o/u/v1.2.3"; # nix-update: skip
  };
}
""".encode()
    report = _discover_and_annotate(source)
    by_name = {item.name: item for item in report.inputs}

    assert (
        by_name["héllo-🚀"].classification == InputClassification.SKIPPED_BY_ANNOTATION
    )
    assert by_name["héllo-🚀"].annotation is not None
    assert by_name["héllo-🚀"].annotation.kind == AnnotationKind.SKIP

    assert by_name["pin"].classification == InputClassification.COMMIT_PIN
    assert by_name["pin"].annotation is None

    assert len(report.errors) == 2
    assert any(
        err.input_name == "pin" and err.code == ErrorCode.ANNOTATION_ERROR
        for err in report.errors
    )
    # "a.follows".flake = false is NOT a follows binding; it must be reported as orphaned.
    assert any("orphaned" in err.message and err.line == 4 for err in report.errors)
