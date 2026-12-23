{
  flake,
  pkgs,
  system,
  lib,
}: let
  homeName =
    if system == "aarch64-darwin"
    then "inf10906@FCV4TW0H2P"
    else "vince@v";
  home = flake.homeConfigurations.${homeName};
  enabled =
    (home.extendModules {
      modules = [
        {
          modules.ai.agents.pi.enable = lib.mkForce true;
          modules.ai.mcp.home-assistant = {
            enable = lib.mkForce true;
            url = lib.mkForce "https://ha.example.test";
          };
        }
      ];
    }).config;
  disabled =
    (home.extendModules {
      modules = [{modules.ai.mcp.home-assistant.enable = lib.mkForce false;}];
    }).config;
  package = enabled.modules.ai.mcp.home-assistant.package;
in {
  systems = ["x86_64-linux" "aarch64-darwin"];
  assertions = {
    registered = enabled.modules.ai.agents.pi.mcpServers ? home-assistant;
    commandIsPackage = enabled.modules.ai.agents.pi.mcpServers.home-assistant.command == lib.getExe package;
    urlExported = enabled.home.sessionVariables.HASS_URL == "https://ha.example.test";
    tokenFromPassage = lib.hasInfix "passage apis/home-assistant" enabled.home.sessionVariables.HASS_TOKEN;
    disableRemovesServer = !(disabled.modules.ai.agents.pi.mcpServers ? home-assistant);
    disableRemovesVariables = !(disabled.home.sessionVariables ? HASS_URL) && !(disabled.home.sessionVariables ? HASS_TOKEN);
    unrelatedServerSurvives = disabled.modules.ai.agents.pi.mcpServers ? context7;
  };
  checks.mcp =
    pkgs.runCommand "home-assistant-mcp-readonly" {
      nativeBuildInputs = [pkgs.python3];
    } ''
      python ${./test-mcp.py} ${lib.getExe package}
      touch $out
    '';
}
