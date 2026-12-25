{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  push-cache = flake.packages.${system}.push-cache;
  fake = name: pkgs.writeShellScriptBin name (builtins.readFile (./fake + "/${name}.sh"));
in {
  assertions.pre-push-hook = let
    hook = flake.checks.${system}.pre-commit-check.config.hooks.push-cache;
  in
    if system == "x86_64-linux"
    then
      hook.enable
      && hook.stages == ["pre-push"]
      && hook.always_run
      && hook.verbose
      && !hook.pass_filenames
      && lib.hasSuffix "/bin/push-cache --best-effort .#checks.x86_64-linux.module-tests" hook.entry
    else !hook.enable;

  assertions.upload-account-unprivileged =
    if system == "x86_64-linux"
    then let
      cfg = flake.nixosConfigurations.falcon.config;
    in
      cfg.users.users.cache-upload.isSystemUser
      && cfg.users.users.cache-upload.group == "cache-upload"
      && cfg.users.users.cache-upload.extraGroups == []
      && !(builtins.elem "cache-upload" cfg.nix.settings.trusted-users)
      && !(builtins.elem "@cache-upload" cfg.nix.settings.trusted-users)
    else true;

  checks.behavior =
    pkgs.runCommand "push-cache-behavior" {
      nativeBuildInputs = [push-cache (fake "nix") (fake "nix-store") (fake "automation-ssh")];
    } ''
      bash ${./behavior.sh}
      touch $out
    '';
}
