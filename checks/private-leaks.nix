{pkgs}: {
  enable = true;
  name = "private-leaks";
  description = "Reject agent session IDs, private keys and home paths";
  entry = "${pkgs.python3}/bin/python3 ${./private-leaks.py}";
}
