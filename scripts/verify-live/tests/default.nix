{pkgs, ...}: {
  systems = ["x86_64-linux" "aarch64-linux"];

  checks.unit = pkgs.runCommand "verify-live-unit-doctor" {nativeBuildInputs = [pkgs.python3];} ''
    DOCTOR=${../unit_doctor.py} PYTHONDONTWRITEBYTECODE=1 \
      python3 ${./test_unit_doctor.py} -v
    touch $out
  '';
}
