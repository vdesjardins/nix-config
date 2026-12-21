{
  flake,
  pkgs,
  system,
  ...
}: let
  push-cache = flake.packages.${system}.push-cache;
  fake = name: pkgs.writeShellScriptBin name (builtins.readFile (./fake + "/${name}.sh"));
in {
  checks.behavior =
    pkgs.runCommand "push-cache-behavior" {
      nativeBuildInputs = [push-cache (fake "nix") (fake "nix-store") (fake "ssh")];
    } ''
      bash ${./behavior.sh}
      touch $out
    '';
}
