{
  fetchFromGitHub,
  lib,
  stdenvNoCC,
}:
stdenvNoCC.mkDerivation {
  pname = "addy-agent-skills";
  version = "0-unstable-2026-12-02";

  src = fetchFromGitHub {
    owner = "addyosmani";
    repo = "agent-skills";
    rev = "57d90c8b288b6d87787e6451f24af6e095ef4488";
    hash = "sha256-AjTH0d/+BcRkmM1Ltzxl8XqJ98ZxBSl5RF6TbUrpgPA=";
  };

  dontBuild = true;

  # Keep the source layout and supporting references; discovery is curated
  # separately by the Home Manager collections module.
  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/addy-agent-skills
    cp -r . $out/share/addy-agent-skills/
    runHook postInstall
  '';

  meta = {
    description = "Addy Osmani's engineering workflow skills";
    homepage = "https://github.com/addyosmani/agent-skills";
    license = lib.licenses.mit;
    platforms = lib.platforms.all;
  };
}
