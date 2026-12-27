{
  config,
  lib,
  inputs,
  pkgs,
  ...
}: let
  inherit (inputs.nur.legacyPackages.${pkgs.stdenv.hostPlatform.system}.repos.rycee.firefox-addons) buildFirefoxXpiAddon;

  cfg = config.modules.ai.mcp.browse;
  command = lib.getExe cfg.package;
in {
  options.modules.ai.mcp.browse = {
    enable = lib.mkEnableOption "Browse MCP browser control for enabled agents";
    package = lib.mkOption {
      type = lib.types.package;
      default = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.opencode-browse.overrideAttrs (old: {
        # Relay tests allow only two seconds for mock browsers to connect.
        # Avoid contention between concurrent browser instances on busy builders.
        checkFlags = (old.checkFlags or []) ++ ["--test-threads=1"];
      });
      description = "Browse package from the pinned llm-agents input";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [cfg.package pkgs.ffmpeg] ++ lib.optional pkgs.stdenv.hostPlatform.isLinux pkgs.xdg-utils;

    # Keep the add-on on the CLI's version: they share a relay protocol.
    modules.desktop.browsers.firefox.extensions = [
      {
        package = buildFirefoxXpiAddon {
          pname = "opencode-browse";
          version = "0.5.1";
          addonId = "browse@anoma.ly";
          url = "https://addons.mozilla.org/firefox/downloads/file/5423987/opencode_browse-0.5.1.xpi";
          sha256 = "de6602b5a3de5414d51f49e9498e935c4de5064f23f2d20597c109395781c2d9";
          meta.platforms = lib.platforms.all;
        };
        area = "navbar";
      }
    ];

    modules.ai.registry.mcpServers.browse = {
      inherit command;
      args = ["mcp"];
    };
  };
}
