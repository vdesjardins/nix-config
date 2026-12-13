{
  lib,
  buildGoModule,
  fetchFromGitHub,
  gitMinimal,
}:
buildGoModule (finalAttrs: {
  pname = "open-code-review";
  version = "1.14.12";

  src = fetchFromGitHub {
    owner = "alibaba";
    repo = "open-code-review";
    tag = "v${finalAttrs.version}";
    hash = "sha256-lvMHRoLg6f/cYW2KpzwitFb4i96WuL6dt15SvydxINY=";
  };

  vendorHash = "sha256-u5X+xLh4TGZgn2ZgyMqXZcdquNPxvV7+zpU+RseyR/w=";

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
