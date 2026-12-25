{
  lib,
  passage,
  rage,
  writeShellApplication,
}:
writeShellApplication {
  name = "passage-env";
  # Callers may run with a stripped environment, so nothing is taken from the
  # session: passage and its age implementation are pinned.
  text = ''
    PASSAGE_BIN=''${PASSAGE_BIN:-${lib.getExe passage}}
    PASSAGE_AGE=''${PASSAGE_AGE:-${lib.getExe rage}}
    ${builtins.readFile ./passage-env.sh}
  '';
  meta = {
    description = "Run a command with passage entries exported only to it";
    platforms = lib.platforms.unix;
  };
}
