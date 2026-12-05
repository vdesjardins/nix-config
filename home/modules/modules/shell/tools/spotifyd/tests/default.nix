{flake, ...}: {
  systems = ["x86_64-linux" "aarch64-linux"];
  assertions = import ./assertions.nix {
    inherit flake;
    homeName = "vince@v";
  };
}
