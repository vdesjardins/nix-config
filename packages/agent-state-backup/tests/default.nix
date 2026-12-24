{
  flake,
  pkgs,
  system,
  ...
}: {
  systems = ["x86_64-linux" "aarch64-linux"];

  checks.behavior =
    pkgs.runCommand "agent-state-backup-behavior" {
      nativeBuildInputs = [flake.packages.${system}.agent-state-backup pkgs.restic pkgs.sqlite pkgs.python3];
      storeFile = pkgs.writeText "managed" "managed by nix";
    } ''
      bash ${./behavior.sh}
      touch $out
    '';
}
