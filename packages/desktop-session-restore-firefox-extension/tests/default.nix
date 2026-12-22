{
  flake,
  pkgs,
  system,
  ...
}: let
  pkg = flake.packages.${system}.desktop-session-restore-firefox-extension;
in {
  systems = ["x86_64-linux" "aarch64-linux"];

  checks = {
    background = pkgs.runCommand "session-restore-firefox-background-tests" {} ''
      BACKGROUND_JS=${../src/background.js} \
        ${pkgs.nodejs}/bin/node --test ${./background.test.js}
      touch $out
    '';

    # The host manifest, the XPI and the add-on id must agree or nothing connects.
    wiring = pkgs.runCommand "session-restore-firefox-wiring" {} ''
      ${pkgs.python3}/bin/python3 - <<'EOF'
      import json, zipfile
      manifest = json.load(zipfile.ZipFile(
          "${pkg}/share/mozilla/extensions/{ec8030f7-c20a-464f-9b0e-13a3a9e97384}/${pkg.addonId}.xpi"
      ).open("manifest.json"))
      host = json.load(open(
          "${flake.packages.${system}.desktop-session-restore}/lib/mozilla/native-messaging-hosts/desktop_session_restore.json"
      ))
      assert manifest["browser_specific_settings"]["gecko"]["id"] == "${pkg.addonId}"
      assert host["allowed_extensions"] == ["${pkg.addonId}"]
      assert host["name"] in open("${../src/background.js}").read()
      EOF
      touch $out
    '';
  };
}
