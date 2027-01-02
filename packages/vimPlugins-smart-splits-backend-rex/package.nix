{
  lib,
  vimUtils,
}:
vimUtils.buildVimPlugin {
  pname = "smart-splits-backend-rex";
  version = "0.1.0";

  src = lib.fileset.toSource {
    root = ./.;
    fileset = lib.fileset.unions [
      ./lua
      ./scripts
    ];
  };

  doCheck = false;

  meta = {
    description = "Rex terminal multiplexer backend for smart-splits.nvim v3";
    license = lib.licenses.mit;
    platforms = lib.platforms.unix;
  };
}
