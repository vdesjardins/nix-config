{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  harness = import (flake.outPath + "/checks/module-independence-eval.nix") {inherit flake system;};
  independence = harness.checkModule {
    name = "desktop/video/isocast";
    module = flake.outPath + "/home/modules/modules/desktop/video/isocast";
    optionPath = ["modules" "desktop" "video" "isocast"];
    explicitDeps = [(flake.outPath + "/home/modules/modules/ai/registry")];
    extraEnableConfig.modules.desktop.video.isocast.mcp.enable = true;
    extraProjection = c: {servers = builtins.attrNames c.modules.ai.registry.mcpServers;};
  };

  home = flake.homeConfigurations."vince@v";
  extend = settings: (home.extendModules {modules = [settings];}).config;
  agents = ["pi" "claude-code" "codex" "antigravity" "opencode" "zaly"];
  host = extend {modules.ai.agents = lib.genAttrs agents (_: {enable = lib.mkForce true;});};
  noMcp = extend {modules.desktop.video.isocast.mcp.enable = lib.mkForce false;};

  server = host.modules.ai.registry.mcpServers.isocast;
in {
  systems = ["x86_64-linux"];

  assertions = {
    independence = independence.ok || throw (builtins.toJSON independence);
    enabled-on-vince-v = host.modules.desktop.video.isocast.enable;
    enabled-installs-package = builtins.any (p: lib.getName p == "isocast") host.home.packages;
    mcp-serves-stdio = server.args == ["mcp"];
    mcp-enabled-for-every-agent = lib.all (agent: (host.modules.ai.registry.resolveMcp agent).isocast.enabled) (agents ++ ["nixvim"]);
    mcp-disables-alone =
      !(noMcp.modules.ai.registry.mcpServers ? isocast)
      && noMcp.modules.ai.registry.mcpServers ? context7
      && builtins.any (p: lib.getName p == "isocast") noMcp.home.packages;
  };

  checks.mcp =
    pkgs.runCommand "isocast-mcp-tests" {
      nativeBuildInputs = [pkgs.python3];
    } ''
      export HOME="$TMPDIR/home" XDG_RUNTIME_DIR="$TMPDIR/run"
      mkdir -m 700 -p "$HOME" "$XDG_RUNTIME_DIR"
      python3 ${./test-mcp.py} ${server.command} ${lib.escapeShellArgs server.args}
      touch $out
    '';
}
