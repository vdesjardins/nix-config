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
  assertions = {
    pre-push-hook = let
      hook = flake.checks.${system}.pre-commit-check.config.hooks.push-cache;
    in
      if builtins.elem system ["x86_64-linux" "aarch64-darwin"]
      then
        hook.enable
        && hook.stages == ["pre-push"]
        && hook.always_run
        && hook.verbose
        && !hook.pass_filenames
        && lib.hasSuffix "/bin/push-cache --best-effort .#checks.${system}.module-tests" hook.entry
      else !hook.enable;

    upload-account-unprivileged =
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

    upload-keys-declared =
      if system == "x86_64-linux"
      then let
        cfg = flake.nixosConfigurations.falcon.config;
        keys = cfg.users.users.cache-upload.openssh.authorizedKeys.keys;
      in
        keys
        != []
        && lib.all (lib.hasPrefix "restrict ssh-ed25519 ") keys
        && lib.any (lib.hasPrefix "cache-upload-v:") cfg.nix.settings.extra-trusted-public-keys
        && lib.hasInfix "AuthorizedKeysFile /etc/ssh/authorized_keys.d/%u" cfg.services.openssh.extraConfig
      else true;
  };

  checks.behavior =
    pkgs.runCommand "push-cache-behavior" {
      nativeBuildInputs = [push-cache (fake "nix") (fake "nix-store") (fake "automation-ssh")];
    } ''
      bash ${./behavior.sh}
      touch $out
    '';
}
