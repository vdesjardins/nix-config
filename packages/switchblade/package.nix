{
  autoPatchelfHook,
  cairo,
  curl,
  dbus,
  dpkg,
  fetchurl,
  fontconfig,
  freetype,
  gdk-pixbuf,
  glib,
  harfbuzz,
  lib,
  libnotify,
  libpng,
  librsvg,
  libsecret,
  libxcb,
  libxkbcommon,
  makeWrapper,
  playerctl,
  pulseaudio,
  sqlite,
  stdenv,
  versionCheckHook,
  vulkan-loader,
  wayland,
  wl-clipboard,
  wtype,
  xdg-utils,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "switchblade";
  version = "0.1.39";

  src = fetchurl {
    url = "https://github.com/anomalyco/switchblade/releases/download/v${finalAttrs.version}/switchblade-${finalAttrs.version}-linux-x64.deb";
    hash = "sha256-S0dh28Ydv+V2JtM5x24YB1uZtIDNq52fGR338LyS+cU=";
  };

  nativeBuildInputs = [autoPatchelfHook dpkg makeWrapper];

  buildInputs = [
    cairo
    fontconfig
    freetype
    harfbuzz
    libpng
    libxcb
    libxkbcommon
    stdenv.cc.cc.lib
    wayland
  ];

  # dlopen()ed, so autoPatchelfHook cannot discover them from DT_NEEDED.
  runtimeDependencies = map lib.getLib [
    dbus
    gdk-pixbuf
    glib
    librsvg
    libsecret
    libxkbcommon
    sqlite
    vulkan-loader
    wayland
  ];

  installPhase = ''
    runHook preInstall
    cp -r usr "$out"
    runHook postInstall
  '';

  # Suffixed so the session's own tools win, including for apps it launches.
  postFixup = ''
    wrapProgram "$out/bin/switchblade" --suffix PATH : ${lib.makeBinPath [
      curl
      libnotify
      playerctl
      pulseaudio
      wl-clipboard
      wtype
      xdg-utils
    ]}
  '';

  nativeInstallCheckInputs = [versionCheckHook];
  doInstallCheck = true;

  meta = {
    description = "Native keyboard launcher";
    homepage = "https://github.com/anomalyco/switchblade";
    changelog = "https://github.com/anomalyco/switchblade/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.mit;
    sourceProvenance = [lib.sourceTypes.binaryNativeCode];
    platforms = ["x86_64-linux"];
    mainProgram = "switchblade";
  };
})
