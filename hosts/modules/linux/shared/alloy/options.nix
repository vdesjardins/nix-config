{lib, ...}: {
  options.services.alloy.extraConfigFiles = lib.mkOption {
    type = lib.types.attrsOf lib.types.path;
    default = {};
    description = ''
      Additional Alloy config fragments, keyed by file name without the
      `.alloy` suffix. Lets feature modules register their own collection
      pipelines so they disappear when the feature is disabled.
    '';
  };
}
