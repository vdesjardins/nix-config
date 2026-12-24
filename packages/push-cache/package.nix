{
  coreutils,
  jq,
  writeShellApplication,
}:
writeShellApplication {
  name = "push-cache";
  # nix and ssh come from the caller's PATH, so the host's daemon and ssh
  # configuration apply.
  runtimeInputs = [coreutils jq];
  text = builtins.readFile ./push-cache.sh;
  meta.description = "Push locally built closures to the Harmonia cache host";
}
