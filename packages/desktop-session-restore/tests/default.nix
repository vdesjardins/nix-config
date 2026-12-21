{
  flake,
  pkgs,
  system,
  ...
}: let
  pkg = flake.packages.${system}.desktop-session-restore;
in {
  systems = ["x86_64-linux" "aarch64-linux"];

  checks.unit-tests = pkgs.runCommand "desktop-session-restore-unit-tests" {} ''
    export PYTHONPATH="${../.}"
    ${pkgs.python3}/bin/python3 -m unittest discover -s "${./.}" -p "test_*.py" -v
    env -i ${pkg}/bin/desktop-session-restore --version | grep -q "desktop-session-restore 0.1.0"
    touch $out
  '';
}
