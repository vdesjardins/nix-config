{
  flake,
  lib,
  pkgs,
  ...
}: let
  home = flake.homeConfigurations."vince@v";
  cfg = home.config;
  extend = settings: (home.extendModules {modules = [settings];}).config;
  withoutRex = extend {modules.shell.tools.rex.enable = lib.mkForce false;};
  completionsOf = config: lib.filter (p: lib.getName p == "rex-completions") config.home.packages;
  completions = lib.head (completionsOf cfg);
  nushellSource = lib.findFirst (lib.hasSuffix "-completion.nu") null (lib.splitString "\n" cfg.programs.nushell.extraConfig);
in {
  systems = ["x86_64-linux"];
  assertions = {
    rexCompletionsInstalled = lib.length (completionsOf cfg) == 1;
    rexNushellCompletionSourced = nushellSource != null;
    disablingRexRemovesCompletions =
      completionsOf withoutRex
      == []
      && !(lib.any (lib.hasSuffix "-completion.nu") (lib.splitString "\n" withoutRex.programs.nushell.extraConfig));
    rexEnabled = cfg.programs.rex.enable && cfg.services.rex.enable;
    rexUserServiceConfigured = cfg.systemd.user.services ? rex;
    rexConfigManaged = cfg.xdg.configFile ? "rex/init.lua";
    rexUsesLocalSocketOnly = cfg.services.rex.extraListen == [] && !cfg.services.rex.allowAnonymous;
    rexTailscaleConfigured =
      cfg.services.rex.tailscale.enable
      && cfg.services.rex.tailscale.hostname == "rex-v"
      && !cfg.services.rex.tailscale.allowTailnetMembers
      && cfg.services.rex.tailscale.authKeyFile == null;
    disablingRexRemovesProgramAndService =
      !withoutRex.programs.rex.enable
      && !withoutRex.services.rex.enable
      && !withoutRex.services.rex.tailscale.enable
      && !(withoutRex.systemd.user.services ? rex)
      && !(withoutRex.xdg.configFile ? "rex/init.lua");
  };
  checks.rexCompletions =
    pkgs.runCommand "rex-completions-check" {
      nativeBuildInputs = [cfg.programs.rex.package pkgs.bashInteractive pkgs.nushell pkgs.zsh];
    } ''
      export HOME="$TMPDIR"
      bash ${./completion.bash} ${pkgs.bash-completion} ${completions}
      zsh -fc 'fpath=(${completions}/share/zsh/site-functions $fpath); autoload -Uz compinit; compinit -u -D; [[ $_comps[rex] == _rex ]] && autoload +X _rex'
      test -s ${completions}/share/fish/vendor_completions.d/rex.fish
      nu --no-config-file ${pkgs.writeText "rex-completion-test.nu" ''
        $env.config.completions.external.completer = {|spans| ["previous"] }
        ${nushellSource}
        source ${./completion-test.nu}
      ''}
      touch "$out"
    '';
  checks.rexBinaryAndConfig = pkgs.runCommand "rex-binary-and-config-check" {} ''
    ${lib.getExe cfg.programs.rex.package} version >/dev/null
    REX_CONFIG=${cfg.xdg.configFile."rex/init.lua".source} ${lib.getExe cfg.programs.rex.package} config check >/dev/null
    grep -q 'rex.bind("ctrl+space>z", "pane.zoom")' ${cfg.xdg.configFile."rex/init.lua".source}
    grep -q 'rex.bind("ctrl+space>v", "pane.split", { direction = "right" })' ${cfg.xdg.configFile."rex/init.lua".source}
    grep -q 'rex.bind("alt+h", "pane.resize", { direction = "left", amount = 5 })' ${cfg.xdg.configFile."rex/init.lua".source}
    grep -q 'rex.bind("alt+j", "pane.resize", { direction = "down", amount = 5 })' ${cfg.xdg.configFile."rex/init.lua".source}
    grep -q 'rex.bind("alt+k", "pane.resize", { direction = "up", amount = 5 })' ${cfg.xdg.configFile."rex/init.lua".source}
    grep -q 'rex.bind("alt+l", "pane.resize", { direction = "right", amount = 5 })' ${cfg.xdg.configFile."rex/init.lua".source}
    touch "$out"
  '';
}
