{
  flake,
  lib,
  system,
  ...
}: let
  home = flake.homeConfigurations."vince@v";
  fixture = {
    passagePrefix = "test/backups";
    repositoryPrefix = "/tmp/restic-test";
  };
  identity = "/home/example/test identity";
  configured = value:
    (home.extendModules {
      modules = [{modules.services.sqlite-backups.passageIdentityFile = lib.mkForce value;}];
    }).config;
  disabled =
    (home.extendModules {
      modules = [{modules.services.sqlite-backups.enable = lib.mkForce false;}];
    }).config;
  readsWithIdentity = cfg:
    lib.all (lib.hasInfix (lib.escapeShellArg "PASSAGE_IDENTITIES_FILE=${identity}")) (
      (map (name: cfg.services.restic.backups.${name}.passwordCommand) ["bookmarks" "repwise"])
      ++ [cfg.home.activation.sqlite-backup-credentials.data]
    );
  harness = import (flake.outPath + "/checks/module-independence-eval.nix") {inherit flake system;};
  independence = harness.checkModule {
    name = "sqlite-backups";
    module = ../default.nix;
    optionPath = ["modules" "services" "sqlite-backups"];
    explicitDeps = [];
    extraEnableConfig.modules.services.sqlite-backups = fixture // {passageIdentityFile = identity;};
  };
in {
  systems = ["x86_64-linux"];
  assertions = {
    independent = independence.ok || throw (builtins.toJSON independence);
    scoped-identity = readsWithIdentity (configured identity);
    default-identity = !lib.hasInfix "PASSAGE_IDENTITIES_FILE=" (configured null).services.restic.backups.bookmarks.passwordCommand;
    disabled-no-activation = !(disabled.home.activation ? sqlite-backup-credentials);
    disabled-no-timers = !(disabled.services.restic.backups ? bookmarks || disabled.services.restic.backups ? repwise);
  };
}
