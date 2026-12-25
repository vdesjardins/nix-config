{
  flake,
  pkgs,
  system,
  lib,
}: let
  package = flake.packages.${system}.passage-env;
in {
  checks.behavior =
    pkgs.runCommand "passage-env-behavior" {
      nativeBuildInputs = [package];
    } ''
      bash ${./behavior.sh} ${lib.getExe pkgs.bash}
      touch $out
    '';
}
