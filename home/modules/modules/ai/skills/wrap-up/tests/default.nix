{
  flake,
  pkgs,
  system,
  ...
}: let
  homeName =
    if system == "x86_64-linux"
    then "vince@v"
    else "inf10906@FCV4TW0H2P";
  home = flake.homeConfigurations.${homeName};
  skillSource = home.config.home.file.".pi/agent/skills/wrap-up".source;
in {
  systems = ["x86_64-linux" "aarch64-darwin"];

  checks.skill-scripts = pkgs.runCommand "wrap-up-skill-scripts" {} ''
    for script in cleanup_worktree.py wait-for-pr-checks.py; do
      test -x "${skillSource}/scripts/$script"
      head -n1 "${skillSource}/scripts/$script" | grep -Eq '^#!/nix/store/[^ ]+/bin/python3'
    done
    ! grep -Eq '(^|[ `])python3 ' "${skillSource}/SKILL.md"
    touch "$out"
  '';
}
