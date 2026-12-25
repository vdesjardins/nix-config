{pkgs}: {
  enable = true;
  name = "module-test-harness";
  description = "Require module test suites to use the independence harness";
  # Removing a suite must also report its stale exception.
  always_run = true;
  pass_filenames = false;
  entry = "${pkgs.python3}/bin/python3 ${./module-test-harness.py}";
}
