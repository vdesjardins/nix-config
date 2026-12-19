{
  flake,
  lib,
  ...
}: let
  base = flake.homeConfigurations."vince@v";
  enabled = base.config;
  disabled =
    (base.extendModules {
      modules = [{modules.desktop.tools.obsidian.enable = lib.mkForce false;}];
    }).config;

  hasObsidian = cfg: builtins.any (p: (p.pname or p.name or "") == "obsidian") cfg.home.packages;
  hasKey = cfg: cfg.home.file ? "Documents/Obsidian/main/.obsidian/app.json";
  app = enabled.programs.obsidian.vaults.main.settings.app;
in {
  systems = ["x86_64-linux"];

  assertions = {
    enabled-installs-obsidian = hasObsidian enabled;
    enabled-uses-upstream-module = enabled.programs.obsidian.enable;
    enabled-writes-app-json = hasKey enabled;
    enabled-creates-folders = enabled.home.activation ? obsidianVaultFolders;
    disabled-removes-obsidian = !(hasObsidian disabled);
    disabled-removes-app-json = !(hasKey disabled);
    disabled-removes-folders = !(disabled.home.activation ? obsidianVaultFolders);
    disabled-keeps-logseq = disabled.modules.desktop.tools.logseq.enable;
    vault-uses-relative-markdown-links = app.useMarkdownLinks && app.newLinkFormat == "relative";
  };
}
