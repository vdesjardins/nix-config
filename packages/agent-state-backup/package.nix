{
  lib,
  python3,
  restic,
  writeShellApplication,
}:
writeShellApplication {
  name = "agent-state-backup";
  # passage and ssh come from the caller's PATH, so the user's identities and
  # ssh configuration apply.
  runtimeInputs = [python3 restic];
  text = ''
    STAGE_SCRIPT=${./stage.py}
    PATHS_FILE=''${PATHS_FILE:-${./paths.txt}}
    EXCLUDES_FILE=''${EXCLUDES_FILE:-${./excludes.txt}}
    ${builtins.readFile ./agent-state-backup.sh}
  '';
  meta = {
    description = "Back up AI agent, shell and browser state to an encrypted restic repository";
    platforms = lib.platforms.linux;
  };
}
