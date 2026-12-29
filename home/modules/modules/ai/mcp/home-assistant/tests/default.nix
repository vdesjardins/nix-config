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
            passageIdentityFile = lib.mkForce null;
            tokenPassageEntry = lib.mkForce "apis/home-assistant/test/token";
          };
        }
      ];
    }).config;
  disabled =
    (home.extendModules {
      modules = [{modules.ai.mcp.home-assistant.enable = lib.mkForce false;}];
    }).config;
  scoped =
    (home.extendModules {
      modules = [
        {
          modules.ai.agents.pi.enable = lib.mkForce true;
          modules.ai.mcp.home-assistant = {
            enable = lib.mkForce true;
            url = lib.mkForce "https://ha.example.test";
            passageIdentityFile = lib.mkForce "/test/runtime/mcp.agekey";
            tokenPassageEntry = lib.mkForce "test/mcp/home-assistant/token";
          };
        }
      ];
    }).config;
  scopedWrapper = scoped.modules.ai.agents.pi.mcpServers.home-assistant.command;
  package = enabled.modules.ai.mcp.home-assistant.package;
  wrapper = enabled.modules.ai.agents.pi.mcpServers.home-assistant.command;
in {
  systems = ["x86_64-linux" "aarch64-darwin"];
  assertions = {
    registered = enabled.modules.ai.agents.pi.mcpServers ? home-assistant;
    commandIsWrapper = lib.hasSuffix "-mcp-home-assistant" enabled.modules.ai.agents.pi.mcpServers.home-assistant.command;
    noAgentEnvironment = !(enabled.modules.ai.agents.pi.mcpServers.home-assistant ? env);
    nothingExportedToSession = !(enabled.home.sessionVariables ? HASS_URL) && !(enabled.home.sessionVariables ? HASS_TOKEN);
    disableRemovesServer = !(disabled.modules.ai.agents.pi.mcpServers ? home-assistant);
    unrelatedServerSurvives = disabled.modules.ai.agents.pi.mcpServers ? context7;
  };
  checks.mcp =
    pkgs.runCommand "home-assistant-mcp-readonly" {
      nativeBuildInputs = [pkgs.python3];
    } ''
      python ${./test-mcp.py} ${lib.getExe package}
      grep -q "passage-env" ${wrapper}
      grep -q "HASS_TOKEN=apis/home-assistant/" ${wrapper}
      grep -q "HASS_URL=https://ha.example.test" ${wrapper}
      grep -q "PASSAGE_IDENTITIES_FILE=/test/runtime/mcp.agekey" ${scopedWrapper}
      grep -q "PASSAGE_ENV_REQUIRE_ALL=1" ${scopedWrapper}
      grep -q "HASS_TOKEN=test/mcp/home-assistant/token" ${scopedWrapper}
      touch $out
    '';
}
