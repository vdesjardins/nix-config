{pkgs, ...}: {
  systems = ["x86_64-linux" "aarch64-darwin"];

  checks.unit = pkgs.runCommand "private-leaks-unit" {nativeBuildInputs = [pkgs.python3];} ''
    CHECKER=${../../private-leaks.py} PYTHONDONTWRITEBYTECODE=1 \
      python3 ${./test_private_leaks.py} -v
    touch $out
  '';
}
