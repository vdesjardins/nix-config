{pkgs}: let
  python = pkgs.python3.withPackages (ps: [ps.pyyaml]);
in {
  enable = true;
  name = "beads-config";
  description = "Keep the public repository Beads configuration local-only";
  always_run = true;
  pass_filenames = false;
  entry = "${python}/bin/python3 ${./beads-config.py} .beads/config.yaml";
}
