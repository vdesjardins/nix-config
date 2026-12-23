{
  fetchFromGitHub,
  vimUtils,
}:
vimUtils.buildVimPlugin {
  pname = "codecompanion-history";
  version = "2.0.1-unstable-2026-12-20";

  src = fetchFromGitHub {
    owner = "ravitemer";
    repo = "codecompanion-history.nvim";
    rev = "add148f888ca776ac0cd7b5664aff06a808cffc3";
    hash = "sha256-sSHyy/T05tC5+SiJhELMcqa2msp+4vQXlD5zvewSzK0=";
  };

  doCheck = false;

  meta.homepage = "https://github.com/ravitemer/codecompanion-history.nvim";
}
