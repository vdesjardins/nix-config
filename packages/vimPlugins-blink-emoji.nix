{
  fetchFromGitHub,
  vimUtils,
}:
vimUtils.buildVimPlugin {
  pname = "blink-emoji";
  version = "0-unstable-2026-11-27";

  src = fetchFromGitHub {
    owner = "moyiz";
    repo = "blink-emoji.nvim";
    rev = "1ea4ef2e4699ef1a517a56a4e05ceba68c31be68";
    hash = "sha256-8nbGHJwgUd7XM6nem4TgB5agJM7HH5+CXP+50zBAHx0=";
  };

  doCheck = false;

  meta = {
    description = "Emoji source for blink.cmp";
    homepage = "https://github.com/moyiz/blink-emoji.nvim";
  };
}
