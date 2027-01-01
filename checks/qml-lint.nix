# Shared by the quickshell-qml-lint hook and the module suite.
{pkgs}:
pkgs.writeShellApplication {
  name = "quickshell-qml-lint";
  runtimeInputs = [pkgs.coreutils pkgs.findutils pkgs.qt6.qtdeclarative];
  text = ''
    shell_dir="$(realpath -s "$1")"
    shift
    files=("$@")
    if [ "''${#files[@]}" -eq 0 ]; then
      mapfile -t files < <(find -L "$shell_dir" -name '*.qml' | sort)
    fi
    test "''${#files[@]}" -gt 0

    qmllint \
      -I ${pkgs.qt6.qtdeclarative}/lib/qt-6/qml \
      -I ${pkgs.quickshell}/lib/qt-6/qml \
      -I "$shell_dir" \
      -I "$shell_dir/services" \
      -I "$shell_dir/components" \
      -I "$shell_dir/widgets" \
      --import error \
      --unresolved-type error \
      --missing-property error \
      "''${files[@]}"
  '';
}
