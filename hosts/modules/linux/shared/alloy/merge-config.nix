pkgs: base: fragments:
pkgs.runCommand "alloy-config" {} ''
  mkdir -p "$out"
  cp ${base}/*.alloy "$out/"
  ${pkgs.lib.concatStringsSep "\n" (pkgs.lib.mapAttrsToList (name: file: ''cp ${file} "$out"/${pkgs.lib.escapeShellArg "${name}.alloy"}'') fragments)}
''
