"""Offline fixture tests for structural flake input discovery (nix-dsm.2)."""

from __future__ import annotations

import json
from pathlib import Path

import jsonschema
from flake_release_updater import (
    SAFE_REF_RE,
    DeclarationForm,
    ErrorCode,
    InputClassification,
    LockCorroborationStatus,
    validate_inventory,
)
from flake_release_updater.discovery import discover_flake_inputs, discover_flake_source
from hypothesis import given, settings
from hypothesis import strategies as st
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


def test_representative_repo_shapes_spans_and_classifications() -> None:
    source = b"""{
  description = "Synthetic fixture matching repository flake shapes";

  inputs = {
    # Dotted branch-tracked and non-GitHub inputs
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    nixpkgs-2605.url = "github:nixos/nixpkgs/nixos-26.05";
    supported-systems.url = "path:./systems";

    # Dotted with follows and separate flake = false
    nix-darwin.url = "github:LnL7/nix-darwin";
    nix-darwin.inputs.nixpkgs.follows = "nixpkgs";
    tmux-tokyo-night.url = "github:/fabioluciano/tmux-tokyo-night";
    tmux-tokyo-night.flake = false;

    # Nested with deep follows overrides (must not appear as top-level inputs)
    hunk = {
      url = "github:modem-dev/hunk";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        bun2nix.inputs.treefmt-nix.inputs.nixpkgs.follows = "nixpkgs-2605";
      };
    };

    # Nested SemVer candidate with inline comment
    pi = {
      url = "github:earendil-works/pi/v1.7.0"; # current pin
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Nested tarball (unsupported_url_form)
    rex = {
      url = "https://pkgs.superlogical.com/rex/nix/preview.tar.gz";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Quoted attribute names, flake = false, commit pin, prerelease, query suffixes
    "quoted-semver".url = "github:example/tool/1.2.3+build.4?dir=nix&shallow=1";
    "quoted-nested" = {
      url = "github:example/lib/0123456789abcdef0123456789abcdef01234567";
      flake = false;
    };
    prerelease-pin.url = "github:example/pre/v1.0.0-rc.1";
    custom-tag.url = "github:example/custom/release-2.0.0";

    # Dynamic / interpolated / computed URLs (never evaluated or edited)
    interp.url = "github:example/dyn/${version}";
    computed.url = someVar;
    concat.url = "github:example/concat/" + tag;
  };

  # Top-level dotted inputs.<name> form
  inputs.top-dotted.url = "github:example/top/v2.1.0?submodules=1";
  inputs.top-dotted.flake = false;
  inputs.top-dotted.inputs.nixpkgs.follows = "nixpkgs";

  outputs = { self, ... }: { };
}
"""
    lock_data = {
        "root": "root",
        "nodes": {
            "root": {
                "inputs": {
                    "nixpkgs": "nixpkgs_6",
                    "pi": "pi",
                    "quoted-semver": "quoted-semver",
                    "quoted-nested": "quoted-nested",
                }
            },
            "nixpkgs_6": {
                "locked": {"rev": "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"},
                "original": {
                    "type": "github",
                    "owner": "NixOS",
                    "repo": "nixpkgs",
                    "ref": "nixos-unstable",
                },
            },
            "pi": {
                "locked": {"rev": "fb0fe823539f6d04850f6e34748c01f01f212e1f"},
                "original": {
                    "type": "github",
                    "owner": "earendil-works",
                    "repo": "pi",
                    "ref": "v1.7.0",
                },
            },
            "quoted-semver": {
                "locked": {"rev": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"},
                "original": {
                    "type": "github",
                    "owner": "example",
                    "repo": "tool",
                    "ref": "1.2.0",
                },
            },
            "quoted-nested": {
                "locked": {"rev": "0123456789abcdef0123456789abcdef01234567"},
                "original": {
                    "type": "github",
                    "owner": "other-org",
                    "repo": "lib",
                    "ref": "main",
                },
            },
        },
    }

    report = discover_flake_source(
        source, flake_path="/repo/flake.nix", lock_data=lock_data
    )
    validate_inventory(report)
    _inventory_validator().validate(report.to_dict())
    assert report.errors == []

    by_name = {item.name: item for item in report.inputs}
    # Ensure follows / nested overrides never leaked as top-level inputs
    assert "bun2nix" not in by_name
    assert "treefmt-nix" not in by_name
    assert [item.name for item in report.inputs] == sorted(by_name)

    # pi: nested SemVer candidate with exact byte spans and matched lock
    pi = by_name["pi"]
    assert pi.declaration_form == DeclarationForm.NESTED
    assert pi.is_flake is True
    assert pi.classification == InputClassification.CANDIDATE_SEMVER
    assert pi.github is not None
    assert (pi.github.owner, pi.github.repo, pi.github.ref) == (
        "earendil-works",
        "pi",
        "v1.7.0",
    )
    assert pi.ref_span is not None
    assert source[pi.ref_span.start_byte : pi.ref_span.end_byte] == b"v1.7.0"
    assert (
        source[pi.url_span.start_byte : pi.url_span.end_byte]
        == b'"github:earendil-works/pi/v1.7.0"'
    )
    assert source[pi.binding_span.start_byte : pi.binding_span.end_byte].startswith(
        b"pi = {"
    )
    assert pi.lock_corroboration.status == LockCorroborationStatus.MATCHED

    # nixpkgs: case-insensitive owner match via nodes[root].inputs indirection (nixpkgs_6)
    nixpkgs = by_name["nixpkgs"]
    assert nixpkgs.classification == InputClassification.BRANCH_OR_NON_SEMVER
    assert nixpkgs.lock_corroboration.status == LockCorroborationStatus.MATCHED
    assert nixpkgs.lock_corroboration.original_owner == "NixOS"

    # quoted-semver: allowlisted query params + subdir + stale_ref lock
    qsem = by_name["quoted-semver"]
    assert qsem.declaration_form == DeclarationForm.DOTTED
    assert qsem.classification == InputClassification.CANDIDATE_SEMVER
    assert qsem.github is not None
    assert qsem.github.query == "dir=nix&shallow=1"
    assert qsem.github.subdir == "nix"
    assert qsem.ref_span is not None
    assert source[qsem.ref_span.start_byte : qsem.ref_span.end_byte] == b"1.2.3+build.4"
    assert qsem.lock_corroboration.status == LockCorroborationStatus.STALE_REF
    assert qsem.lock_corroboration.original_ref == "1.2.0"

    # quoted-nested: flake=false, commit_pin, repo_mismatch takes precedence over stale_ref
    qnest = by_name["quoted-nested"]
    assert qnest.declaration_form == DeclarationForm.NESTED
    assert qnest.is_flake is False
    assert qnest.classification == InputClassification.COMMIT_PIN
    assert qnest.lock_corroboration.status == LockCorroborationStatus.REPO_MISMATCH

    # tmux-tokyo-night: legacy leading slash -> no_ref, separate dotted flake = false
    tmux = by_name["tmux-tokyo-night"]
    assert tmux.is_flake is False
    assert tmux.classification == InputClassification.NO_REF
    assert tmux.ref_span is None
    assert tmux.github is not None
    assert (tmux.github.owner, tmux.github.repo, tmux.github.ref) == (
        "fabioluciano",
        "tmux-tokyo-night",
        None,
    )
    assert tmux.lock_corroboration.status == LockCorroborationStatus.MISSING_NODE

    # top-dotted: top-level inputs.<name>.url + flake = false + submodules query
    top = by_name["top-dotted"]
    assert top.declaration_form == DeclarationForm.DOTTED
    assert top.is_flake is False
    assert top.classification == InputClassification.CANDIDATE_SEMVER
    assert top.github is not None
    assert top.github.query == "submodules=1"
    assert top.github.subdir is None
    assert top.ref_span is not None
    assert source[top.ref_span.start_byte : top.ref_span.end_byte] == b"v2.1.0"

    # Prerelease and custom tag are conservatively non-SemVer (until nix-dsm.3 annotations)
    assert (
        by_name["prerelease-pin"].classification
        == InputClassification.BRANCH_OR_NON_SEMVER
    )
    assert (
        by_name["custom-tag"].classification == InputClassification.BRANCH_OR_NON_SEMVER
    )

    # Non-GitHub inputs
    assert (
        by_name["supported-systems"].classification
        == InputClassification.UNSUPPORTED_URL_FORM
    )
    assert (
        by_name["supported-systems"].lock_corroboration.status
        == LockCorroborationStatus.NOT_APPLICABLE
    )
    assert by_name["rex"].classification == InputClassification.UNSUPPORTED_URL_FORM

    # Dynamic URLs
    for dyn_name in ("interp", "computed", "concat"):
        item = by_name[dyn_name]
        assert item.classification == InputClassification.DYNAMIC_URL
        assert item.url_literal is None
        assert item.github is None
        assert item.ref_span is None
        assert item.lock_corroboration.status == LockCorroborationStatus.NOT_APPLICABLE


def test_unsupported_url_forms_and_disallowed_query_params() -> None:
    source = b"""{
  inputs = {
    with-ref-param.url = "github:o/r/v1.0.0?ref=v2.0.0";
    with-rev-param.url = "github:o/r/v1.0.0?rev=deadbeef";
    with-narhash.url = "github:o/r/v1.0.0?narHash=sha256-abc";
    with-host.url = "github:o/r/v1.0.0?host=ghe.local";
    with-unknown.url = "github:o/r/v1.0.0?foo=bar";
    multi-segment.url = "github:o/r/heads/main";
    gitlab-in.url = "gitlab:o/r/v1.0.0";
    escaped-str.url = "github:o/r/v1.0.0\\n";
    indented-str.url = ''github:o/r/v1.0.0'';
  };
}
"""
    report = discover_flake_source(
        source, lock_data={"root": "root", "nodes": {"root": {}}}
    )
    validate_inventory(report)
    _inventory_validator().validate(report.to_dict())
    assert report.errors == []
    assert len(report.inputs) == 9
    for item in report.inputs:
        assert item.classification == InputClassification.UNSUPPORTED_URL_FORM
        assert item.github is None
        assert item.ref_span is None
        assert item.lock_corroboration.status == LockCorroborationStatus.NOT_APPLICABLE


def test_missing_and_malformed_lock_files(tmp_path: Path) -> None:
    flake = tmp_path / "flake.nix"
    flake.write_text(
        '{ inputs.pi.url = "github:earendil-works/pi/v1.7.0"; }\n', encoding="utf-8"
    )

    # Missing flake.lock
    missing_report = discover_flake_inputs(flake)
    validate_inventory(missing_report)
    _inventory_validator().validate(missing_report.to_dict())
    assert (
        missing_report.inputs[0].lock_corroboration.status
        == LockCorroborationStatus.MISSING_LOCK_FILE
    )

    # Malformed flake.lock
    lock_file = tmp_path / "flake.lock"
    lock_file.write_text("{not valid json", encoding="utf-8")
    malformed_report = discover_flake_inputs(flake)
    validate_inventory(malformed_report)
    _inventory_validator().validate(malformed_report.to_dict())
    assert (
        malformed_report.inputs[0].lock_corroboration.status
        == LockCorroborationStatus.MALFORMED_LOCK
    )


def test_syntax_error_and_io_error_fail_closed(tmp_path: Path) -> None:
    bad_source = b'{ inputs = { pi.url = "github:o/r/v1.0.0" ; ; }\n'
    syntax_report = discover_flake_source(bad_source)
    _inventory_validator().validate(syntax_report.to_dict())
    assert syntax_report.inputs == []
    assert len(syntax_report.errors) == 1
    assert syntax_report.errors[0].code == ErrorCode.DISCOVERY_ERROR

    missing_flake = tmp_path / "does-not-exist.nix"
    io_report = discover_flake_inputs(missing_flake)
    _inventory_validator().validate(io_report.to_dict())
    assert io_report.flake_sha256 is None
    assert io_report.inputs == []
    assert len(io_report.errors) == 1
    assert io_report.errors[0].code == ErrorCode.IO_ERROR


def test_adversarial_query_values_and_url_boundaries() -> None:
    source = b"""{
  inputs = {
    frag-in-dir.url = "github:o/r/v1.2.3?dir=nix#packages";
    space-in-dir.url = "github:o/r/v1.2.3?dir=my dir";
    bad-pct.url = "github:o/r/v1.2.3?dir=%ZZ";
    trailing-amp.url = "github:o/r/v1.2.3?dir=nix&";
    dup-key.url = "github:o/r/v1.2.3?dir=a&dir=b";
    leading-slash-ref.url = "github:/o/r/v1.2.3";
    trailing-slash.url = "github:o/r/";
    empty-repo.url = "github:o//v1.2.3";
    encoded-slash-ref.url = "github:o/r/v1.2.3%2Fextra";
    valid-pct-dir.url = "github:o/r/v1.2.3?shallow=1&dir=sub%20dir";
  };
}
"""
    report = discover_flake_source(
        source, lock_data={"root": "root", "nodes": {"root": {}}}
    )
    validate_inventory(report)
    _inventory_validator().validate(report.to_dict())
    assert report.errors == []

    by_name = {item.name: item for item in report.inputs}
    for bad in (
        "frag-in-dir",
        "space-in-dir",
        "bad-pct",
        "trailing-amp",
        "dup-key",
        "leading-slash-ref",
        "trailing-slash",
        "empty-repo",
        "encoded-slash-ref",
    ):
        assert by_name[bad].classification == InputClassification.UNSUPPORTED_URL_FORM
        assert by_name[bad].ref_span is None
        assert by_name[bad].github is None

    valid = by_name["valid-pct-dir"]
    assert valid.classification == InputClassification.CANDIDATE_SEMVER
    assert valid.github is not None
    assert valid.github.query == "shallow=1&dir=sub%20dir"
    assert valid.github.subdir == "sub%20dir"


def test_dynamic_and_empty_attrpaths_fail_closed_consistently() -> None:
    # Root dynamic inputs.${name}.url fails closed
    root_dyn = discover_flake_source(b'{ inputs.${name}.url = "github:o/r/v1.0.0"; }\n')
    _inventory_validator().validate(root_dyn.to_dict())
    assert len(root_dyn.errors) == 1
    assert root_dyn.errors[0].code == ErrorCode.DISCOVERY_ERROR

    # Nested computed field inside input attrset fails closed
    nested_dyn = discover_flake_source(
        b'{ inputs.x = { url = "github:o/r/v1.2.3"; ${"url"} = "github:other/r/main"; }; }\n'
    )
    _inventory_validator().validate(nested_dyn.to_dict())
    assert len(nested_dyn.errors) == 1
    assert nested_dyn.errors[0].code == ErrorCode.DISCOVERY_ERROR
    assert nested_dyn.errors[0].input_name == "x"
    assert nested_dyn.inputs == []

    # Empty quoted input name fails closed (never emits schema-invalid name="")
    empty_name = discover_flake_source(b'{ inputs."".url = "github:o/r/v1.2.3"; }\n')
    _inventory_validator().validate(empty_name.to_dict())
    assert len(empty_name.errors) == 1
    assert empty_name.errors[0].code == ErrorCode.DISCOVERY_ERROR
    assert empty_name.inputs == []

    # Escaped quoted attr name fails closed consistently in both root and nested forms
    for snippet in (
        b'{ inputs."a\\"b".url = "github:o/r/v1.2.3"; }\n',
        b'{ inputs = { "a\\"b".url = "github:o/r/v1.2.3"; }; }\n',
    ):
        esc_report = discover_flake_source(snippet)
        _inventory_validator().validate(esc_report.to_dict())
        assert len(esc_report.errors) == 1
        assert esc_report.errors[0].code == ErrorCode.DISCOVERY_ERROR

    # Excluded nested override with dynamic dep segment does NOT falsely error
    override_report = discover_flake_source(
        b'{ inputs = { x.url = "github:o/r/v1.2.3"; x.inputs.${dep}.follows = "n"; }; }\n'
    )
    validate_inventory(override_report)
    _inventory_validator().validate(override_report.to_dict())
    assert override_report.errors == []
    assert [i.name for i in override_report.inputs] == ["x"]


def test_metadata_only_nested_flake_false_and_lock_hardening(tmp_path: Path) -> None:
    # Separate metadata-only nested block updates is_flake on dotted URL input
    source = b'{ inputs.x.url = "github:o/r/v1.2.3"; inputs.x = { flake = false; }; }\n'
    report = discover_flake_source(
        source, lock_data={"root": "root", "nodes": {"root": {}}}
    )
    validate_inventory(report)
    _inventory_validator().validate(report.to_dict())
    assert report.errors == []
    assert len(report.inputs) == 1
    assert report.inputs[0].is_flake is False

    # Deeply nested JSON (RecursionError) in flake.lock yields malformed_lock without crashing
    flake = tmp_path / "flake.nix"
    flake.write_text(
        '{ inputs.pi.url = "github:earendil-works/pi/v1.7.0"; }\n', encoding="utf-8"
    )
    (tmp_path / "flake.lock").write_text("[" * 5000 + "]" * 5000, encoding="utf-8")
    deep_report = discover_flake_inputs(flake)
    validate_inventory(deep_report)
    _inventory_validator().validate(deep_report.to_dict())
    assert (
        deep_report.inputs[0].lock_corroboration.status
        == LockCorroborationStatus.MALFORMED_LOCK
    )

    # Ill-typed original.ref (int 42) and non-dict nodes[root].inputs ([]) -> malformed_lock
    bad_ref_type = discover_flake_source(
        b'{ inputs.x.url = "github:o/r"; }\n',
        lock_data={
            "root": "root",
            "nodes": {
                "root": {"inputs": {"x": "x"}},
                "x": {
                    "original": {"type": "github", "owner": "o", "repo": "r", "ref": 42}
                },
            },
        },
    )
    assert (
        bad_ref_type.inputs[0].lock_corroboration.status
        == LockCorroborationStatus.MALFORMED_LOCK
    )

    bad_root_inputs = discover_flake_source(
        b'{ inputs.x.url = "github:o/r"; }\n',
        lock_data={"root": "root", "nodes": {"root": {"inputs": []}}},
    )
    assert (
        bad_root_inputs.inputs[0].lock_corroboration.status
        == LockCorroborationStatus.MALFORMED_LOCK
    )


def test_multibyte_utf8_exact_byte_spans_and_columns() -> None:
    source = (
        '{ /* é */ inputs."工具" = { url = /* π */ "github:o/r/v1.2.3"; flake = false; }; }\n'
    ).encode()
    report = discover_flake_source(
        source, lock_data={"root": "root", "nodes": {"root": {}}}
    )
    validate_inventory(report)
    _inventory_validator().validate(report.to_dict())
    assert report.errors == []
    assert len(report.inputs) == 1

    item = report.inputs[0]
    assert item.name == "工具"
    assert item.is_flake is False
    expected_binding = 'inputs."工具" = { url = /* π */ "github:o/r/v1.2.3"; flake = false; };'.encode()
    expected_url = b'"github:o/r/v1.2.3"'
    expected_ref = b"v1.2.3"

    assert (
        source[item.binding_span.start_byte : item.binding_span.end_byte]
        == expected_binding
    )
    assert source[item.url_span.start_byte : item.url_span.end_byte] == expected_url
    assert item.ref_span is not None
    assert source[item.ref_span.start_byte : item.ref_span.end_byte] == expected_ref

    # 1-based UTF-8 byte columns on line 1
    assert item.binding_span.start_line == 1
    assert item.binding_span.start_col == source.index(expected_binding) + 1
    assert item.url_span.start_line == 1
    assert item.url_span.start_col == source.index(expected_url) + 1
    assert item.ref_span.start_line == 1
    assert item.ref_span.start_col == source.index(expected_ref) + 1


_JSON_VALUE = st.recursive(
    st.none() | st.booleans() | st.integers(-10_000, 10_000) | st.text(max_size=24),
    lambda children: (
        st.lists(children, max_size=4)
        | st.dictionaries(st.text(max_size=12), children, max_size=4)
    ),
    max_leaves=20,
)

_SAFE_NIX_STR_CHARS = st.characters(
    blacklist_characters='\x00\\"\r\n$',
    blacklist_categories=("Cs",),
)


@settings(max_examples=100, deadline=None)
@given(raw_text=st.text(max_size=120))
def test_pbt_raw_text_never_crashes_and_validates(raw_text: str) -> None:
    report = discover_flake_source(
        raw_text.encode("utf-8", errors="replace"),
        lock_data={"root": "root", "nodes": {"root": {}}},
    )
    validate_inventory(report)
    _inventory_validator().validate(report.to_dict())


@settings(max_examples=150, deadline=None)
@given(
    url_body=st.text(alphabet=_SAFE_NIX_STR_CHARS, max_size=80),
    prefix=st.sampled_from(["github:", "github:/", "gitlab:", "path:", ""]),
)
def test_pbt_fuzzed_urls_preserve_span_and_safety_invariants(
    prefix: str, url_body: str
) -> None:
    url = prefix + url_body
    source = f'{{ inputs.pkg.url = "{url}"; }}\n'.encode()
    report = discover_flake_source(
        source, lock_data={"root": "root", "nodes": {"root": {}}}
    )
    validate_inventory(report)
    _inventory_validator().validate(report.to_dict())
    assert report.errors == []
    assert len(report.inputs) == 1

    item = report.inputs[0]
    if item.ref_span is not None:
        assert item.github is not None
        assert item.github.ref is not None
        assert SAFE_REF_RE.fullmatch(item.github.ref)
        assert source[
            item.ref_span.start_byte : item.ref_span.end_byte
        ] == item.github.ref.encode("utf-8")
    if item.github is not None and item.github.query is not None:
        assert "#" not in item.github.query
        assert not any(ch.isspace() for ch in item.github.query)


@settings(max_examples=150, deadline=None)
@given(lock_payload=_JSON_VALUE)
def test_pbt_arbitrary_lock_json_never_crashes(lock_payload: object) -> None:
    source = b'{ inputs.pi.url = "github:earendil-works/pi/v1.7.0"; }\n'
    report = discover_flake_source(source, lock_data=lock_payload)  # type: ignore[arg-type]
    validate_inventory(report)
    _inventory_validator().validate(report.to_dict())
    assert report.errors == []
    assert len(report.inputs) == 1
    assert isinstance(
        report.inputs[0].lock_corroboration.status, LockCorroborationStatus
    )


@settings(max_examples=100, deadline=None)
@given(
    comment=st.text(alphabet=_SAFE_NIX_STR_CHARS, max_size=24).filter(
        lambda s: "*/" not in s and "/*" not in s
    ),
    name=st.text(alphabet=_SAFE_NIX_STR_CHARS, min_size=1, max_size=20),
    major=st.integers(0, 99),
    minor=st.integers(0, 99),
    patch=st.integers(0, 99),
)
def test_pbt_utf8_comment_and_quoted_name_exact_spans(
    comment: str, name: str, major: int, minor: int, patch: int
) -> None:
    ref = f"v{major}.{minor}.{patch}"
    url = f"github:owner/repo/{ref}"
    binding_str = f'inputs."{name}" = {{ url = "{url}"; }};'
    source = f"{{ /* {comment} */ {binding_str} }}\n".encode()

    report = discover_flake_source(
        source, lock_data={"root": "root", "nodes": {"root": {}}}
    )
    validate_inventory(report)
    assert report.errors == []
    assert len(report.inputs) == 1

    item = report.inputs[0]
    assert item.name == name
    assert item.classification == InputClassification.CANDIDATE_SEMVER
    expected_binding = binding_str.encode("utf-8")
    expected_url = f'"{url}"'.encode()
    expected_ref = ref.encode("utf-8")

    assert (
        source[item.binding_span.start_byte : item.binding_span.end_byte]
        == expected_binding
    )
    assert source[item.url_span.start_byte : item.url_span.end_byte] == expected_url
    assert item.ref_span is not None
    assert source[item.ref_span.start_byte : item.ref_span.end_byte] == expected_ref
    assert item.ref_span.start_col == source.index(expected_ref) + 1
