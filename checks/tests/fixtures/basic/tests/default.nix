{
  flake,
  pkgs,
  ...
}: {
  assertions.example =
    if flake.badType or false
    then "not a boolean"
    else !(flake.failFixture or false);
  checks.script = pkgs.runCommand "module-test-fixture" {} ''
    test 2 -eq 2
    touch $out
  '';
}
