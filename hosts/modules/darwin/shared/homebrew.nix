{pkgs, ...}: {
  homebrew = {
    enable = true;
    taps = ["anomalyco/tap"];
    casks = ["anomalyco/tap/hex"];
    prefix =
      if pkgs.stdenv.hostPlatform.system == "aarch64-darwin"
      then "/opt/homebrew"
      else "/usr/local";
    onActivation = {
      # Preserve existing installs until the live Homebrew inventory is reconciled.
      cleanup = "none";
      autoUpdate = true;
      upgrade = true;
    };
  };
}
