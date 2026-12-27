_inputs: _final: prev: let
  # llama.cpp downloads these at configure time unless given a populated checkout.
  shadercSources = prev.runCommand "ollama-shaderc-sources" {} ''
    cp -r ${prev.shaderc.src} $out
    chmod -R u+w $out
    mkdir -p $out/third_party
    ln -s ${prev.glslang.src} $out/third_party/glslang
    ln -s ${prev.spirv-tools.src} $out/third_party/spirv-tools
    ln -s ${prev.spirv-headers.src} $out/third_party/spirv-headers
  '';
in {
  # WAITING(ollama): Drop once nixpkgs builds the Vulkan runner offline (NixOS/nixpkgs#606755).
  ollama-vulkan = prev.ollama-vulkan.overrideAttrs (old: {
    nativeBuildInputs = old.nativeBuildInputs ++ [prev.python3];
    postPatch =
      old.postPatch
      + ''
        substituteInPlace "$TMPDIR/llama-cpp-src/ggml/src/ggml-vulkan/cmake/shaderc.cmake" \
          --replace-fail 'set(GGML_VULKAN_SHADERC_SOURCE_DIR "" CACHE' \
            'set(GGML_VULKAN_SHADERC_SOURCE_DIR "${shadercSources}" CACHE'
      '';
  });
}
