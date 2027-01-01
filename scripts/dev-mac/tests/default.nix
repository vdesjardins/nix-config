{pkgs, ...}: {
  checks = {
    transport =
      pkgs.runCommand "dev-mac-transport" {
        nativeBuildInputs = [pkgs.bash pkgs.jq];
      } ''
        bash ${./transport.sh} ${../apply.sh}
        touch "$out"
      '';
    home-targets =
      pkgs.runCommand "dev-mac-home-targets" {
        nativeBuildInputs = [pkgs.bash pkgs.gnumake];
      } ''
        bash ${./home-targets.sh} ${../../../Makefile}
        touch "$out"
      '';
    check-transport =
      pkgs.runCommand "dev-mac-check-transport" {
        nativeBuildInputs = [pkgs.bash pkgs.jq];
      } ''
        bash ${./check-transport.sh} ${../check.sh}
        touch "$out"
      '';
  };
}
