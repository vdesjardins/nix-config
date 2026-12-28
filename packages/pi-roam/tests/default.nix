{
  flake,
  pkgs,
  system,
  ...
}: let
  pi-roam = flake.packages.${system}.pi-roam;
in {
  systems = ["x86_64-linux"];

  # Starts a real server on the sandbox loopback.
  checks.behavior =
    pkgs.runCommand "pi-roam-behavior" {
      nativeBuildInputs = [pi-roam pkgs.bubblewrap pkgs.curl pkgs.jq pkgs.nodejs_26];
    } ''
      bash ${./behavior.sh} ${pi-roam} ${./daemon-check.mjs} ${pi-roam.version}
      touch $out
    '';
}
