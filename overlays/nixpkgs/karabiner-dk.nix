_inputs: _final: prev: {
  # WAITING(karabiner-dk >= 8.0.0): drop overlay once nixpkgs updates karabiner-dk
  # sourceVersion to match kanata's darwinDriverVersion (8.0.0).
  karabiner-dk = prev.karabiner-dk.overrideAttrs (_old: {
    sourceVersion = "8.0.0";
    src = prev.fetchFromGitHub {
      owner = "pqrs-org";
      repo = "Karabiner-DriverKit-VirtualHIDDevice";
      tag = "v8.0.0";
      hash = "sha256-wjm2E3WzZVYn/IyjquN4Iae8uu20GQmr3AjpBnKdwEY=";
    };
  });
}
