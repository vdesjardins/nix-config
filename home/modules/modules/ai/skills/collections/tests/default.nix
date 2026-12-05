{
  flake,
  pkgs,
  system,
  ...
}: let
  # These are the existing, evaluable Linux and macOS integration fixtures.
  homeName =
    if system == "aarch64-darwin"
    then "inf10906@FCV4TW0H2P"
    else "vince@v";
  home = flake.homeConfigurations.${homeName}.config;
  results = import ./module.nix {inherit flake homeName;};
  bundle = home.modules.ai.skills.collections.bundle;
  pi = home.modules.ai.agents.pi.package;
in {
  systems = ["x86_64-linux" "aarch64-darwin"];
  assertions =
    builtins.removeAttrs results ["resolver"]
    // {
      resolver = results.resolver == [];
    };
  checks = {
    # Building the bundle runs its local-link/resource validator.
    resources = bundle;
    pi-discovery =
      pkgs.runCommand "skill-collections-pi-discovery" {
        nativeBuildInputs = [pkgs.nodejs];
      } ''
        node ${./pi-discovery.mjs} \
          ${pi}/lib/pi/node_modules/@earendil-works/pi-coding-agent/dist/core/skills.js \
          ${bundle}
        touch $out
      '';
  };
}
