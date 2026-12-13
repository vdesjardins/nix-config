{
  stdenv,
  git,
  python3,
}: let
  inherit (python3.pkgs) pytest;
in
  stdenv.mkDerivation {
    pname = "skill-land-it";
    version = "0.2.0";

    src = ./.;

    nativeBuildInputs = [python3];
    nativeCheckInputs = [git python3 pytest];

    dontConfigure = true;
    dontBuild = true;
    doCheck = true;

    checkPhase = ''
      runHook preCheck
      pytest tests/ -v --tb=short
      runHook postCheck
    '';

    installPhase = ''
      runHook preInstall
      mkdir -p $out/skills/land-it
      cp SKILL.md $out/skills/land-it/
      cp -r references scripts $out/skills/land-it/
      chmod +x $out/skills/land-it/scripts/*.py
      patchShebangs $out/skills/land-it/scripts/
      runHook postInstall
    '';
  }
