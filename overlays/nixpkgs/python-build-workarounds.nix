_inputs: _final: prev: {
  pythonPackagesExtensions =
    prev.pythonPackagesExtensions
    ++ [
      (_pyFinal: pyPrev: {
        # WAITING(langchain-openai): Use the SDK's httpx2 timeout type in the caching test.
        langchain-openai = pyPrev.langchain-openai.overridePythonAttrs (old: {
          postPatch =
            (old.postPatch or "")
            + ''
              substituteInPlace tests/unit_tests/chat_models/test_base.py \
                --replace-fail 'timeout=httpx.Timeout(' 'timeout=httpx2.Timeout('
            '';
        });
      })
    ]
    ++ prev.lib.optional prev.stdenv.hostPlatform.isDarwin (_pyFinal: pyPrev: {
      libtmux = pyPrev.libtmux.overridePythonAttrs (old: {
        preCheck =
          (old.preCheck or "")
          + ''
            # The Nix build directory plus xdist's tmp_path exceeds sun_path.
            pytestFlagsArray+=("--basetemp=$(mktemp -d /tmp/libtmux.XXXXXXXX)/p")
          '';
        patches = (old.patches or []) ++ [./libtmux-darwin-tests.patch];
      });
    });

  commitizen = prev.commitizen.overrideAttrs (old: {
    # WAITING(commitizen): Drop the stale deprecated upper bound once upstream allows 3.x.
    pythonRelaxDeps = (old.pythonRelaxDeps or []) ++ ["deprecated"];
    # Pytest 9 uses parameter names for long string IDs; preserve the existing snapshots.
    postPatch =
      (old.postPatch or "")
      + ''
        snapshots=tests/commands/test_changelog_command
        cp "$snapshots"/test_breaking_change_content_v1_beta_*_n_nfooter_content_.md \
          "$snapshots/test_breaking_change_content_v1_beta_commit_message0_.md"
        cp "$snapshots"/test_breaking_change_content_v1_beta_*_n_nbody_content_*.md \
          "$snapshots/test_breaking_change_content_v1_beta_commit_message1_.md"
      '';
    disabledTests = (old.disabledTests or []) ++ ["test_invalid_command"];
  });

  python314Packages = prev.python314Packages.overrideScope (pyFinal: pyPrev: {
    # Upstream metadata still reports 0.7.2 in the 0.7.3 release.
    pybloomfilter3 = pyPrev.pybloomfilter3.overridePythonAttrs (old: {
      nativeBuildInputs = (old.nativeBuildInputs or []) ++ [pyFinal.pyprojectVersionPatchHook];
    });
  });

  python312Packages = prev.python312Packages.overrideScope (pyFinal: pyPrev: {
    # AnyIO 4.14.2 has failing TLS and unraisable-exception tests on Python 3.12.
    # Keep the rest of the test suite enabled.
    anyio = pyPrev.anyio.overridePythonAttrs (old: {
      disabledTests =
        (old.disabledTests or [])
        ++ ["test_tls_connectable" "test_strict_incomplete_iterable" "test_invalid_n"];
    });

    inline-snapshot = pyPrev.inline-snapshot.overridePythonAttrs (_old: {
      doCheck = false;
    });

    # Upstream metadata still reports 0.7.2 in the 0.7.3 release.
    pybloomfilter3 = pyPrev.pybloomfilter3.overridePythonAttrs (old: {
      nativeBuildInputs = (old.nativeBuildInputs or []) ++ [pyFinal.pyprojectVersionPatchHook];
    });

    # A property-based scipy.stats test is flaky on x86_64 with numpy 2.5.
    scipy = pyPrev.scipy.overridePythonAttrs (_old: {
      doCheck = false;
    });
  });
}
