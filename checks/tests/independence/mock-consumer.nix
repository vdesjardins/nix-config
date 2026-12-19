{lib, ...}: {
  options.modules.poc.consumer = {
    enable = lib.mkEnableOption "mock consumer interface";
    keybindings = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule {
        options.exec = lib.mkOption {
          type = lib.types.str;
          description = "Command to execute";
        };
      });
      default = {};
      description = "Inert registration option for provider modules.";
    };
  };
}
