{pkgs, ...}: {
  checks.transport =
    pkgs.runCommand "dev-mac-transport" {
      nativeBuildInputs = [pkgs.bash pkgs.jq];
    } ''
      bash ${./transport.sh} ${../apply.sh}
      touch "$out"
    '';
}
