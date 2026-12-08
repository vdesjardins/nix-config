{
  fetchFromGitHub,
  vimUtils,
}:
vimUtils.buildVimPlugin rec {
  pname = "snacks.nvim";
  version = "2.32.0";

  src = fetchFromGitHub {
    owner = "folke";
    repo = "snacks.nvim";
    rev = "v${version}";
    hash = "sha256-N51wrhRFnQRDo7f99I8kY/8E6yOdNIq1Q0HRPjnc2gU=";
  };

  doCheck = false;

  meta = {
    description = "🍿 A collection of QoL plugins for Neovim";
    homepage = "https://github.com/folke/snacks.nvim";
  };
}
