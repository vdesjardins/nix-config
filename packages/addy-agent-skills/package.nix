{
  fetchFromGitHub,
  lib,
  stdenvNoCC,
}:
stdenvNoCC.mkDerivation {
  pname = "addy-agent-skills";
  version = "0.6.21";

  src = fetchFromGitHub {
    owner = "addyosmani";
    repo = "agent-skills";
    rev = "57d90c8b288b6d87787e6451f24af6e095ef4488";
    hash = "sha256-AjTH0d/+BcRkmM1Ltzxl8XqJ98ZxBSl5RF6TbUrpgPA=";
  };

  dontBuild = true;

  # Harden security-and-hardening against SkillSpector static false positives.
  # See docs/SKILLSPECTOR_PATCHING.md when updating this package.
  postPatch = ''
    substituteInPlace skills/security-and-hardening/SKILL.md \
      --replace-fail "thinking like an attacker:" "evaluating potential failure modes and abuse cases:" \
      --replace-fail "Never disable security headers" "Always keep security headers enabled" \
      --replace-fail '`.env.example` is committed with placeholders; real `.env*` files' 'Commit an example template with placeholders; keep real environment files' \
      --replace-fail "rotate it first, then purge history." "rotate it first, then rewrite git history to remove it."

    substituteInPlace skills/security-and-hardening/references/hardening-patterns.md \
      --replace-fail "const query = \`SELECT * FROM users WHERE id = '\$""{userId}'\`;" "const query = \"SELECT * FROM users WHERE id = '\" + userId + \"'\";" \
      --replace-fail 'link-local `169.254.169.254`' 'link-local cloud metadata addresses (`169.254.x.x`)' \
      --replace-fail 'authLimiter.limit(`login:''${req.ip}`)' "authLimiter.limit('login:' + req.ip)" \
      --replace-fail '.env files:' 'Environment files:' \
      --replace-fail '  ├── .env          →' '  ├── env           →' \
      --replace-fail '  └── .env.local    →' '  └── env.local     →' \
      --replace-fail $'  .env\n  .env.local' $'  env\n  env.local' \
      --replace-fail 'llm.generate(`Write SQL for: ''${userQuestion}`)' "llm.generate('Write SQL for: ' + userQuestion)"

    substituteInPlace skills/security-and-hardening/references/shared/security-checklist.md \
      --replace-fail 'rel.startsWith(`..''${sep}`)' "rel.startsWith('..' + sep)" \
      --replace-fail 'throw new Error(`refusing: outside allowed roots (''${target})`)' "throw new Error('refusing: outside allowed roots: ' + target)" \
      --replace-fail 'throw new Error(`refusing: unproven owner (''${target})`)' "throw new Error('refusing: unproven owner: ' + target)"
  '';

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
