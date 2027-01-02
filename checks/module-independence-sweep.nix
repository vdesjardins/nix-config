{
  flake,
  system,
  pkgs,
}: let
  inherit (pkgs) lib;
  root = ../home/modules/modules;
  harness = import ./module-independence-eval.nix {inherit flake system;};
  modules =
    flake.lib.mapModulesRecursive' root (path: let
      name = lib.removeSuffix ".nix" (lib.removePrefix "${toString root}/" path);
    in {inherit name path;});
  eligible = {name, ...}:
    name
    != "home"
    && (pkgs.stdenv.hostPlatform.isDarwin || !lib.hasPrefix "darwin/" name)
    && (pkgs.stdenv.hostPlatform.isLinux
      || !(builtins.elem name [
        "ai/tools/hex"
        "desktop/browsers/chromium"
        "desktop/extensions/dconf"
        "desktop/extensions/desktop-toggles"
        "desktop/extensions/dunst"
        "desktop/extensions/niri-window-switcher"
        "desktop/extensions/quickshell"
        "desktop/extensions/rofi"
        "desktop/extensions/swayidle"
        "desktop/extensions/swaylock"
        "desktop/extensions/switchblade"
        "desktop/extensions/switchblade-picker"
        "desktop/extensions/waybar"
        "desktop/extensions/wofi"
        "desktop/extensions/xdg-portal"
        "desktop/tools/darkline"
        "desktop/tools/fcitx5"
        "desktop/tools/imv"
        "desktop/tools/thunar"
        "desktop/video/isocast"
        "desktop/window-managers/hyprland"
        "desktop/window-managers/niri"
        "desktop/window-managers/sway"
        "services/google-drive"
        "services/pi-roam"
        "services/wifi"
        "shell/tools/spotifyd"
      ]));
  # Only the caller-supplied package contract is under test; llm-agents no longer ships cass.
  cassFixture = (pkgs.writeShellScriptBin "cass" "exit 1").overrideAttrs (_: {
    passthru.src = pkgs.writeTextDir "SKILL.md" "coding-agent-search fixture";
  });
  agentModules = [
    "ai/agents/antigravity"
    "ai/agents/claude-code"
    "ai/agents/codex"
    "ai/agents/opencode"
    "ai/agents/pi"
    "ai/agents/zaly"
  ];
  skillProviderModules = [
    "ai/agents/herdr"
    "ai/agents/herdr-app"
    "ai/mcp/knowledge-base"
    "ai/mcp/rea"
    "ai/plugins/hunk"
    "ai/skills/agent-browser"
    "ai/skills/coding-agent-search"
    "ai/skills/collections"
    "ai/skills/conventional-commits"
    "ai/skills/dispatch"
    "ai/skills/flux"
    "ai/skills/land-it"
    "ai/skills/ship-it"
    "ai/skills/skill-creator"
    "ai/skills/skill-reviewer"
    "ai/skills/timewarrior"
    "ai/skills/tmux"
    "ai/skills/wrap-up"
    "ai/skills/writing-skills"
    "ai/tools/beads"
    "ai/tools/crit"
    "ai/tools/graphify"
    "ai/tools/officecli"
    "ai/tools/open-code-review"
    "ai/tools/parallel"
    "shell/tools/leaf"
    "shell/tools/terminal-browser"
  ];
  registryConsumerModules = agentModules ++ ["desktop/editors/nixvim"];
  depIds = name: let
    ids = baseDepIds name;
    needsRegistry =
      builtins.elem name skillProviderModules
      || lib.hasPrefix "ai/mcp/" name
      || builtins.elem name registryConsumerModules
      || name == "desktop/video/isocast"
      || lib.any (id: builtins.elem id registryConsumerModules) ids;
  in
    ids ++ lib.optional needsRegistry "ai/registry";
  baseDepIds = name:
    lib.optional (name == "ai/mcp/knowledge-base") "ai/tools/sandbox-runtime"
    ++ lib.optionals (builtins.elem name ["ai/commands/common" "shell/tools/jujutsu"]) ["ai/agents/pi" "ai/tools/diagnose-crash" "shell/nushell"]
    ++ lib.optionals (name == "shell/tools/atuin") ["ai/agents/codex" "ai/agents/claude-code" "ai/agents/pi" "ai/agents/opencode" "ai/tools/diagnose-crash" "shell/nushell"]
    ++ lib.optional (name == "ai/agents/pi") "shell/nushell"
    ++ lib.optionals (name == "ai/plugins/hunk") (["ai/agents/herdr" "shell/tools/rex"] ++ baseDepIds "shell/tools/rex")
    ++ lib.optionals (name == "shell/tools/leaf") (["shell/tools/rex"] ++ baseDepIds "shell/tools/rex")
    ++ lib.optionals (name == "shell/tools/terminal-browser") (["ai/tools/crit" "shell/tools/leaf"] ++ baseDepIds "shell/tools/leaf")
    ++ lib.optionals (name == "shell/tools/rex") ["ai/agents/antigravity" "ai/agents/codex" "ai/agents/claude-code" "ai/tools/diagnose-crash" "shell/nushell"]
    ++ lib.optionals (name == "desktop/extensions/dunst") ["desktop/window-managers/niri" "desktop/window-managers/hyprland"]
    ++ lib.optionals (name == "services/wifi") ["desktop/extensions/quickshell" "desktop/window-managers/niri"]
    ++ lib.optional (name == "shell/tools/push-cache-key") "shell/tools/automation-ssh"
    ++ lib.optional (name == "shell/tools/claude") "ai/tools/diagnose-crash"
    ++ lib.optional (name == "desktop/tools/darkline") "ai/registry"
    ++ lib.optionals (name == "desktop/extensions/niri-window-switcher") (["desktop/extensions/switchblade-picker"] ++ baseDepIds "desktop/extensions/switchblade-picker")
    ++ lib.optionals (name == "desktop/extensions/switchblade-picker") (["desktop/extensions/switchblade"] ++ baseDepIds "desktop/extensions/switchblade")
    ++ lib.optional (builtins.elem name ["ai/tools/hex" "desktop/extensions/quickshell" "desktop/extensions/rofi" "desktop/extensions/shortcut-overlay" "desktop/extensions/desktop-toggles" "desktop/extensions/switchblade" "desktop/tools/screen-recorder" "desktop/tools/ocr" "desktop/tools/satty"]) "desktop/window-managers/niri"
    ++ lib.optional (builtins.elem name ["desktop/extensions/rofi" "desktop/extensions/rofi-rbw" "desktop/extensions/wofi" "desktop/extensions/swayidle" "desktop/extensions/shortcut-overlay" "desktop/extensions/desktop-toggles" "desktop/tools/screen-recorder" "desktop/tools/ocr" "desktop/tools/satty" "desktop/extensions/switchblade"]) "desktop/window-managers/hyprland"
    ++ lib.optionals (builtins.elem name ["desktop/extensions/desktop-toggles" "desktop/tools/screen-recorder"]) ["desktop/extensions/waybar" "desktop/extensions/quickshell"]
    ++ lib.optional (name == "desktop/extensions/desktop-toggles") "desktop/extensions/switchblade-picker"
    ++ lib.optionals (name == "desktop/terminal/ghostty") ["desktop/editors/nixvim" "@nixvim"]
    ++ lib.optional (name == "shell/tools/granted") "desktop/browsers/firefox"
    ++ lib.optional (builtins.elem name (map (n: "shell/tools/${n}") ["git" "istioctl" "jiratui" "joshuto" "kubectl" "nix" "podman" "terraform" "terragrunt" "timewarrior"] ++ ["ai/agents/opencode" "ai/mcp/mcporter"])) "shell/nushell"
    ++ lib.optional (builtins.elem name ["ai/mcp/browse" "desktop/browsers/bitwarden" "desktop/browsers/session-restore-identity" "desktop/browsers/tridactyl"]) "desktop/browsers/firefox"
    ++ lib.optionals (name == "desktop/tools/session-restore") ["desktop/browsers/session-restore-identity" "desktop/browsers/firefox"]
    ++ lib.optional (builtins.elem name ["ai/agents/claude-code" "ai/agents/codex" "ai/agents/opencode" "ai/agents/pi"]) "ai/tools/diagnose-crash"
    ++ lib.optional (name == "desktop/editors/nixvim") "@nixvim"
    ++ lib.optional (name == "shell/tools/try") "@try"
    ++ lib.optional (builtins.elem name [
      "darwin/karabiner"
      "desktop/gaming/lutris"
      "shell/tools/k9s"
      "shell/tools/ssh"
    ]) "home";
  resolve = id:
    if id == "@nixvim"
    then flake.inputs.nixvim.homeModules.nixvim
    else if id == "@try"
    then flake.inputs.try.homeModules.default
    else root + "/${id}";
  specs = map (m: m // {ids = depIds m.name;}) (builtins.filter eligible modules);
  groups = builtins.groupBy (m: builtins.toJSON m.ids) specs;
  baselines = lib.mapAttrs (_: members: harness.emptySurface (map resolve (builtins.head members).ids) (_: {})) groups;
  mkResult = {
    name,
    path,
    ids,
  }: let
    option =
      if name == "shell/tools/awscli"
      then "shell/tools/awscli2"
      else name;
    result = harness.checkModule {
      inherit name;
      module = path;
      extraEnableConfig = lib.setAttrByPath (["modules"] ++ lib.splitString "/" option) ({
          "ai/tools/coding-agent-search".package = cassFixture;
          "ai/skills/coding-agent-search".package = cassFixture;
          "desktop/extensions/rofi".font = "monospace 10";
          "desktop/extensions/wofi".font = "monospace 10";
          "desktop/terminal/ghostty" = {
            font = "monospace";
            font-italic = "monospace";
            font-bold = "monospace";
            font-bold-italic = "monospace";
            theme = "TokyoNight";
          };
          "desktop/extensions/dunst".font = "monospace 10";
          "desktop/extensions/swaylock".font = "monospace";
          "desktop/tools/imv".font = "monospace:10";
          "desktop/tools/zathura".font = "monospace 10";
          "desktop/terminal/wezterm" = {
            font = "monospace";
            font-italic = "monospace";
            color-scheme = "Builtin Solarized Dark";
          };
          "ai/mcp/grafana".grafanaUrl = "https://grafana.example.invalid";
          "ai/mcp/home-assistant".url = "https://ha.example.invalid";
          "desktop/tools/keepassxc".git.remoteUrl = "https://example.invalid/vault.git";
          "services/sqlite-backups" = {
            passagePrefix = "test/backups";
            repositoryPrefix = "/tmp/restic-test";
          };
          "desktop/window-managers/niri".wallpapersPath = "/home/independence-poc/Pictures/Wallpapers";
          "desktop/window-managers/hyprland".wallpapersPath = "/home/independence-poc/Pictures/Wallpapers";
          "shell/tools/bat".color-scheme = "${flake.packages.${system}.colorscheme-tokyonight}/share/themes/tokyonight/extras/sublime/tokyonight_night.tmTheme";
          "shell/tools/fzf".color-scheme = "${flake.packages.${system}.tinted-fzf}/share/tinted-fzf/bash/base16-tokyo-night-dark.config";
        }.${
          name
        } or {
        });
      explicitDeps = map resolve ids;
      emptyRes = baselines.${builtins.toJSON ids};
      optionPath = ["modules"] ++ lib.splitString "/" option;
    };
    key = "isolated-${lib.replaceStrings ["/"] ["-"] name}";
  in
    lib.nameValuePair key result;
  results = builtins.listToAttrs (map mkResult specs);
in {
  inherit results;
  batches = lib.mapAttrsToList (_: members: map (m: "isolated-${lib.replaceStrings ["/"] ["-"] m.name}") members) groups;
  checks =
    lib.mapAttrs (key: result:
      builtins.addErrorContext "checking ${result.name} on ${system}" (
        if result.ok
        then pkgs.writeText key "${result.name}: passed\n"
        else throw "${result.name}: ${builtins.toJSON result.violations}"
      ))
    results;
}
