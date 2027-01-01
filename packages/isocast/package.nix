{
  addDriverRunpath,
  alsa-lib,
  aws-lc,
  cmake,
  dbus,
  fetchFromGitHub,
  fontconfig,
  freetype,
  glib-networking,
  gsettings-desktop-schemas,
  gst_all_1,
  gtk4,
  lib,
  libGL,
  libx11,
  libxcursor,
  libxi,
  libxkbcommon,
  libxrandr,
  makeBinaryWrapper,
  nasm,
  ninja,
  openh264,
  openssl,
  patchelf,
  pipewire,
  pkg-config,
  rustPlatform,
  versionCheckHook,
  vulkan-headers,
  vulkan-loader,
  wayland,
  webkitgtk_6_0,
}: let
  # Loaded with dlopen, so the linker records none of them.
  runtimeLibraries = [
    libGL
    libx11
    libxcursor
    libxi
    libxkbcommon
    libxrandr
    openh264
    pipewire
    vulkan-loader
    wayland
  ];
in
  rustPlatform.buildRustPackage (finalAttrs: {
    pname = "isocast";
    version = "0.0.19";

    src = fetchFromGitHub {
      owner = "anomalyco";
      repo = "isocast";
      tag = "v${finalAttrs.version}";
      hash = "sha256-iGvYbi/bvqwYdQSe3h20OKOqy5EHBkxgw9gZGMVby4Q=";
    };

    cargoHash = "sha256-h3xKoHwXgEA7hPNokvkUyn/rQYyo3KdwSa36E/1be/Y=";

    # The profile upstream ships its releases with.
    buildType = "dist";

    cargoBuildFlags = map (name: "--package=${name}") [
      "isocast-browser"
      "isocast-cli"
      "isocast-daemon"
      "isocast-media"
      "isocast-rune"
      "isocast-vst3"
    ];

    env = {
      ISOCAST_BUILD_COMMIT = "v${finalAttrs.version}";
      ISOCAST_RELEASE_BUILD = "1";
    };

    nativeBuildInputs = [
      cmake
      makeBinaryWrapper
      nasm
      ninja
      patchelf
      pkg-config
      rustPlatform.bindgenHook
    ];

    buildInputs =
      [
        alsa-lib
        aws-lc
        dbus
        fontconfig
        freetype
        gtk4
        openssl
        vulkan-headers
        webkitgtk_6_0
      ]
      ++ (with gst_all_1; [gstreamer gst-plugins-base])
      ++ runtimeLibraries;

    # cmake and ninja are for crates' build scripts, not the workspace itself.
    dontUseCmakeConfigure = true;
    dontUseNinjaBuild = true;
    dontUseNinjaInstall = true;
    dontUseNinjaCheck = true;

    # The rune crates read fonts and shaders from their siblings by workspace
    # path, which vendoring breaks by naming each directory `name-version`.
    preBuild = ''
      for crate in "$NIX_BUILD_TOP"/*-vendor/source-git-*/rune*-[0-9]*; do
        test -d "$crate"
        ln -s "$(basename "$crate")" "''${crate%-*}"
      done
    '';

    # Upstream's tests need a GPU, a Wayland session and capture devices.
    doCheck = false;

    postInstall = ''
      # Installed launchers, shortcuts and the engine call the app isocast-ui.
      mv $out/bin/isocast-rune $out/bin/isocast-ui

      install -Dm644 -t $out/share/applications packaging/linux/dev.isocast.Isocast.desktop
      mkdir -p $out/share/icons
      cp -r packaging/linux/icons/hicolor $out/share/icons/
      install -Dm644 -t $out/share/doc/isocast THIRD_PARTY_NOTICES
    '';

    # Helpers are found by file name next to the running program, and the
    # browser helper checks its own process name, so a wrapper must exec a file
    # with the same name rather than a renamed `.name-wrapped`.
    postFixup = ''
      for program in $out/bin/*; do
        patchelf --add-rpath ${lib.makeLibraryPath runtimeLibraries}:${addDriverRunpath.driverLink}/lib "$program"
      done

      mkdir -p $out/libexec/isocast
      mv $out/bin/isocast-browser $out/bin/isocast-media $out/libexec/isocast/

      makeBinaryWrapper $out/libexec/isocast/isocast-media $out/bin/isocast-media \
        --suffix GST_PLUGIN_SYSTEM_PATH_1_0 : ${lib.makeSearchPath "lib/gstreamer-1.0" (with gst_all_1; [
        gstreamer.out
        gst-libav
        gst-plugins-base
        gst-plugins-good
        gst-plugins-bad
      ])}

      makeBinaryWrapper $out/libexec/isocast/isocast-browser $out/bin/isocast-browser \
        --suffix PATH : ${lib.makeBinPath [gtk4]} \
        --suffix GIO_EXTRA_MODULES : ${glib-networking}/lib/gio/modules \
        --suffix XDG_DATA_DIRS : ${lib.concatMapStringsSep ":" (p: "${p}/share/gsettings-schemas/${p.name}") [gsettings-desktop-schemas gtk4]}
    '';

    nativeInstallCheckInputs = [versionCheckHook];
    doInstallCheck = true;

    meta = {
      description = "Screen and camera recorder that records every source as its own file";
      homepage = "https://github.com/anomalyco/isocast";
      license = with lib.licenses; [mit asl20];
      mainProgram = "isocast";
      platforms = ["x86_64-linux" "aarch64-linux"];
    };
  })
