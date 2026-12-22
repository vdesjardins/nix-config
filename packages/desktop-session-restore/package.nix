{
  lib,
  python3,
  runCommand,
  stdenv,
}: let
  pkg = stdenv.mkDerivation {
    pname = "desktop-session-restore";
    version = "0.1.0";

    src = ./.;

    nativeBuildInputs = [python3];

    dontConfigure = true;
    dontBuild = true;
    doCheck = true;

    checkPhase = ''
      runHook preCheck
      ${python3}/bin/python3 -m unittest discover -s tests -p "test_*.py" -v
      runHook postCheck
    '';

    installPhase = ''
      runHook preInstall
      mkdir -p $out/lib/desktop-session-restore $out/bin
      cp -r desktop_session_restore $out/lib/desktop-session-restore/

      cat > $out/bin/desktop-session-restore <<EOF
      #!${python3}/bin/python3
      import sys
      sys.path.insert(0, "$out/lib/desktop-session-restore")
      from desktop_session_restore.cli import main
      sys.exit(main())
      EOF
      chmod +x $out/bin/desktop-session-restore

      cat > $out/bin/desktop-session-restore-firefox-host <<EOF
      #!${python3}/bin/python3
      import sys
      sys.path.insert(0, "$out/lib/desktop-session-restore")
      from desktop_session_restore.firefox_host import main
      sys.exit(main())
      EOF
      chmod +x $out/bin/desktop-session-restore-firefox-host

      mkdir -p $out/lib/mozilla/native-messaging-hosts
      cat > $out/lib/mozilla/native-messaging-hosts/desktop_session_restore.json <<EOF
      {
        "name": "desktop_session_restore",
        "description": "desktop-session-restore window identity",
        "path": "$out/bin/desktop-session-restore-firefox-host",
        "type": "stdio",
        "allowed_extensions": ["desktop-session-restore@vdesjardins.github.io"]
      }
      EOF
      runHook postInstall
    '';

    passthru.tests = {
      cli-smoke = runCommand "desktop-session-restore-cli-smoke" {} ''
        env -i ${pkg}/bin/desktop-session-restore --version | grep -q "desktop-session-restore 0.1.0"
        env -i ${pkg}/bin/desktop-session-restore --help | grep -q "daemon"
        touch $out
      '';
    };

    meta = with lib; {
      description = "Automatic desktop session-restore daemon and CLI for Niri and Hyprland";
      homepage = "https://github.com/vdesjardins/nix-config";
      license = licenses.mit;
      mainProgram = "desktop-session-restore";
      platforms = platforms.linux;
    };
  };
in
  pkg
