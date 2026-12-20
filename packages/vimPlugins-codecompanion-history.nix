{
  fetchFromGitHub,
  vimUtils,
}:
vimUtils.buildVimPlugin {
  pname = "codecompanion-history";
  version = "2.0.0-unstable-2026-12-17";

  src = fetchFromGitHub {
    owner = "ravitemer";
    repo = "codecompanion-history.nvim";
    rev = "53d980616bfef77f8003dfde7b9211cb6a24ed39";
    hash = "sha256-Cc5LKUI+cVxCBzeeeP1Nw8u/n4Fl/ob2hNqfuEwqI1U=";
  };

  doCheck = false;

  meta.homepage = "https://github.com/ravitemer/codecompanion-history.nvim";
}
