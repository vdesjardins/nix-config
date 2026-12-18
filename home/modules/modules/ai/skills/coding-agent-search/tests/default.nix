{
  flake,
  lib,
  pkgs,
  ...
}: let
  # Neither module may require the removed llm-agents attribute. Supply the
  # same public package contract a caller would, including the upstream doc.
  package = (pkgs.writeShellScriptBin "cass" "exit 1").overrideAttrs (_: {
    passthru.src = pkgs.writeTextDir "SKILL.md" "caller-supplied skill";
  });
  evaluate = skill: tool: peers:
    (flake.inputs.home-manager.lib.homeManagerConfiguration {
      inherit pkgs;
      modules =
        [
          ../.
          ../../../tools/coding-agent-search.nix
          {
            home = {
              username = "test";
              homeDirectory = "/home/test";
              stateVersion = "24.11";
            };
            modules.ai.skills.coding-agent-search = {enable = skill;} // lib.optionalAttrs skill {inherit package;};
            modules.ai.tools.coding-agent-search = {enable = tool;} // lib.optionalAttrs tool {inherit package;};
          }
        ]
        ++ peers;
    }).config;
  noPeers = evaluate true false [];
  codex = evaluate true false [
    ({lib, ...}: {
      options.modules.ai.agents.codex.enable = lib.mkEnableOption "test recipient";
      config.modules.ai.agents.codex.enable = true;
    })
  ];
  path = prefix: "${prefix}/skills/coding-agent-search/SKILL.md";
  disabled = evaluate false false [];
in {
  systems = ["x86_64-linux"];
  assertions = {
    missing-agent-omits-only-its-file = !(builtins.hasAttr (path ".agents") noPeers.home.file) && builtins.hasAttr (path ".pi/agent") noPeers.home.file;
    enabled-agent-gets-file = builtins.hasAttr (path ".agents") codex.home.file;
    tool-alone-installs-package = builtins.elem package (evaluate false true []).home.packages;
    disabled-needs-no-package = !(builtins.elem package disabled.home.packages) && !(builtins.hasAttr (path ".pi/agent") disabled.home.file);
  };
  checks.installed-document = pkgs.runCommand "cass-installed-document" {} ''
    grep -Fxq 'caller-supplied skill' ${codex.home.file.${path ".agents"}.source}
    touch "$out"
  '';
}
