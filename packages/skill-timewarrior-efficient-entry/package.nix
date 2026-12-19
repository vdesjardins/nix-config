{
  runCommand,
  stdenv,
  lib,
  python3,
  timewarrior,
}: let
  inherit (python3.pkgs) pytest;
  skill-timewarrior = stdenv.mkDerivation {
    pname = "skill-timewarrior";
    version = "1.0.0";

    # Use local files as source
    src = ./.;

    # Make dependencies available during build
    # python3 is in nativeBuildInputs so patchShebangs will auto-discover it
    nativeBuildInputs = [python3 pytest];
    buildInputs = [timewarrior];

    # Skip default phases - we're just copying and patching
    dontConfigure = true;
    dontBuild = true;

    installPhase = ''
      # Create output directory structure
      mkdir -p $out/skills/timewarrior-efficient-entry

      # Copy SKILL.md
      cp SKILL.md $out/skills/timewarrior-efficient-entry

      # Copy scripts directory
      cp -r scripts $out/skills/timewarrior-efficient-entry

      # Make scripts executable
      chmod +x $out/skills/timewarrior-efficient-entry/scripts/*.py

      # Patch all shebangs in one go - patchShebangs auto-discovers python3
      # from nativeBuildInputs
      patchShebangs $out/skills/timewarrior-efficient-entry/scripts/

      # The scripts shell out to `timew`; pin it so the skill works without the
      # timewarrior shell module or an agent PATH that includes it.
      substituteInPlace $out/skills/timewarrior-efficient-entry/scripts/*.py \
        --replace-quiet '["timew",' '["${timewarrior}/bin/timew",'
      ! grep -n '\["timew"' $out/skills/timewarrior-efficient-entry/scripts/*.py
    '';

    checkPhase = ''
      echo "=== Running Pytest Test Suite ==="
      echo ""

      # Run pytest with verbose output
      ${pytest}/bin/pytest tests/ -v --tb=short

      echo ""
      echo "=== Test Results ==="
      echo "All tests passed successfully!"
    '';

    passthru.tests.pinned-tools = runCommand "skill-timewarrior-pinned-tools" {} ''
      scripts=${skill-timewarrior}/skills/timewarrior-efficient-entry/scripts
      for f in $scripts/*.py; do
        head -n1 "$f" | grep -Eq '^#!/nix/store/.+/bin/python3$'
        grep -q '"${timewarrior}/bin/timew"' "$f"
      done
      # Empty environment: interpreter and timew must come from the store.
      env -i $scripts/tag_report.py --help | grep -q 'Tag Report'
      touch $out
    '';

    meta = with lib; {
      description = "Timewarrior time tracking skill for OpenCode AI with Python-based tag management and analytics";
      homepage = "https://timewarrior.net/";
      license = licenses.asl20;
      platforms = platforms.all;
      maintainers = ["vdesjardins"];
    };
  };
in
  skill-timewarrior
