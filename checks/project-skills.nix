{pkgs}: {
  enable = true;
  name = "project-skills";
  description = "Check that .agents/skills match the repository";
  # Any file can be what a skill refers to, including a deleted or renamed one.
  always_run = true;
  pass_filenames = false;
  entry = "${pkgs.python3}/bin/python3 ${./project-skills.py}";
}
