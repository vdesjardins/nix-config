{
  flake,
  pkgs,
  ...
}: {
  systems = ["x86_64-linux" "aarch64-darwin"];

  checks = {
    unit = pkgs.runCommand "module-test-harness-unit" {nativeBuildInputs = [pkgs.python3];} ''
      CHECKER=${../../module-test-harness.py} PYTHONDONTWRITEBYTECODE=1 \
        python3 ${./test_module_test_harness.py} -v
      touch $out
    '';
    repository = pkgs.runCommand "module-test-harness-repository" {nativeBuildInputs = [pkgs.python3];} ''
      python3 ${../../module-test-harness.py} --root ${flake.outPath}
      touch $out
    '';
  };
}
