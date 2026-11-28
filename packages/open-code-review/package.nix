{
  lib,
  buildGoModule,
  fetchFromGitHub,
  gitMinimal,
}:
buildGoModule (finalAttrs: {
  pname = "open-code-review";
  version = "1.14.4";

  src = fetchFromGitHub {
    owner = "alibaba";
    repo = "open-code-review";
    tag = "v${finalAttrs.version}";
    hash = "sha256-8Se1l4LO8V3Q0qj6UwiuHyT+vK48Zc9EV6gg6fkTGJg=";
  };

  vendorHash = "sha256-60Z3sPZEW4ELAS5KjtJZ9QaR5oekmnqe1PSLz7hOwkY=";

  subPackages = ["cmd/opencodereview"];

  nativeCheckInputs = [gitMinimal];

  postInstall = ''
    ln -s opencodereview $out/bin/ocr
    mkdir -p $out/share/open-code-review/opencode $out/share/open-code-review/claude-commands
    cp -r skills $out/share/open-code-review/
    cp plugins/open-code-review/opencode/open-code-review.ts $out/share/open-code-review/opencode/
    cp plugins/open-code-review/claude-code/commands/*.md $out/share/open-code-review/claude-commands/
  '';

  meta = {
    description = "Hybrid-architecture AI code review CLI and agent skills";
    homepage = "https://github.com/alibaba/open-code-review";
    changelog = "https://github.com/alibaba/open-code-review/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.asl20;
    mainProgram = "ocr";
    platforms = lib.platforms.all;
  };
})
