{
  flake,
  pkgs,
  ...
}: let
  files = [
    "zsh/functions/tls-decode-bundle"
    "zsh/functions/tls-server-dump"
    "zsh/functions/vault-copy"
  ];
  evaluate = enable: zsh:
    (flake.inputs.home-manager.lib.homeManagerConfiguration {
      inherit pkgs;
      modules = [
        ../.
        ../../vault
        {
          home = {
            username = "test";
            homeDirectory =
              if pkgs.stdenv.hostPlatform.isDarwin
              then "/Users/test"
              else "/home/test";
            stateVersion = "24.11";
          };
          modules.shell.tools.openssl.enable = enable;
          modules.shell.tools.vault.enable = enable;
          programs.zsh.enable = zsh;
        }
      ];
    }).config.xdg.configFile;
  absent = cfg: builtins.all (name: !(builtins.hasAttr name cfg)) files;
in {
  systems = ["x86_64-linux" "aarch64-darwin"];
  assertions = {
    no-source-less-files-without-zsh = absent (evaluate true false);
    no-files-with-tools-disabled = absent (evaluate false true);
    functions-have-sources = builtins.all (name: builtins.pathExists (evaluate true true).${name}.source) files;
  };
}
