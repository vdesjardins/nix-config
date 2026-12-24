{
  flake,
  lib,
  pkgs,
  system,
  ...
}: let
  evalHost = extraModules: extraConfig:
    (flake.inputs.nixpkgs.lib.nixosSystem {
      inherit system;
      specialArgs = {
        inputs = flake.inputs // {self = flake;};
      };
      modules =
        [
          ({
              system.stateVersion = "24.11";
              networking.hostName = "falcon";
              users.users.admin = {
                isNormalUser = true;
                group = "users";
              };
              fileSystems."/" = {
                device = "/dev/null";
                fsType = "ext4";
              };
              boot.loader.grub.enable = false;
            }
            // extraConfig)
        ]
        ++ extraModules;
    }).config;

  withAlloy = [../default.nix ../../alloy/default.nix];
  on = evalHost withAlloy {};
  collectOff = evalHost withAlloy {services.dagu.logs.collect = false;};
  daguOff = evalHost withAlloy {services.dagu.enable = false;};
  alloyOnly = evalHost [../../alloy/default.nix] {};
  daguNoAlloy = evalHost [../default.nix] {};

  alloyGroups = cfg: cfg.systemd.services.alloy.serviceConfig.SupplementaryGroups;
  passthrough = lib.filterAttrs (name: _: lib.hasPrefix "DAGU_ENV_PASSTHROUGH" name || lib.hasPrefix "BEADS_" name) on.systemd.services.dagu.environment;

  alloyConfigText = cfg: builtins.readFile "${cfg.services.alloy.configPath}/dagu-logs.alloy";

  aclScript = pkgs.writeShellApplication {
    name = "dagu-grant-log-acl";
    runtimeInputs = with pkgs; [
      acl
      coreutils
      findutils
    ];
    text = builtins.readFile ../grant-log-acl.sh;
  };
in {
  systems = ["x86_64-linux" "aarch64-linux"];

  assertions = {
    enabled-registers-log-pipeline = on.services.alloy.extraConfigFiles ? dagu-logs;
    enabled-grants-alloy-group = builtins.elem "dagu-logs" (alloyGroups on) && builtins.elem "systemd-journal" (alloyGroups on);
    enabled-installs-acl-timer = on.systemd.timers ? dagu-log-acl && on.systemd.services ? dagu-log-acl;
    enabled-redacts-secrets = lib.hasInfix "redacted-webhook" (alloyConfigText on);
    enabled-excludes-step-output-files = lib.hasInfix "*.output" (alloyConfigText on);

    collect-off-unregisters = !(collectOff.services.alloy.extraConfigFiles ? dagu-logs) && !(builtins.elem "dagu-logs" (alloyGroups collectOff)) && !(collectOff.systemd.timers ? dagu-log-acl) && !(collectOff.users.groups ? dagu-logs);
    collect-off-keeps-service = collectOff.systemd.services ? dagu;
    dagu-off-unregisters = !(daguOff.services.alloy.extraConfigFiles ? dagu-logs) && !(builtins.elem "dagu-logs" (alloyGroups daguOff)) && !(daguOff.systemd.timers ? dagu-log-acl);

    alloy-independent-of-dagu = builtins.elem "systemd-journal" (alloyGroups alloyOnly) && !(builtins.elem "dagu-logs" (alloyGroups alloyOnly)) && !(alloyOnly.services.alloy.extraConfigFiles ? dagu-logs);
    dagu-independent-of-alloy = !(daguNoAlloy.systemd.services ? alloy) && daguNoAlloy.systemd.timers ? dagu-log-acl;
  };

  # Runs the pinned Dagu so a change to its environment filtering is caught.
  checks.step-env-runtime = pkgs.runCommand "test-dagu-step-env" (passthrough
    // {nativeBuildInputs = [flake.packages.${system}.dagu];}) ''
    set -euo pipefail
    export HOME="$TMPDIR" DAGU_HOME="$TMPDIR/dagu" DAGU_DAGS="$TMPDIR/dagu/dags"
    mkdir -p "$DAGU_DAGS"
    cat > "$DAGU_DAGS/child.yaml" <<'DAG'
    steps:
      - name: show
        run: echo "child=$BEADS_DOLT_SERVER_HOST:$BEADS_DOLT_SERVER_PORT" >> "$HOME/seen"
    DAG
    cat > "$DAGU_DAGS/parent.yaml" <<'DAG'
    steps:
      - name: show
        run: echo "parent=$BEADS_DOLT_SERVER_HOST:$BEADS_DOLT_SERVER_PORT" >> "$HOME/seen"
      - name: sub
        depends: [show]
        action: dag.run
        with:
          dag: child
    DAG
    dagu start "$DAGU_DAGS/parent.yaml"
    cat "$HOME/seen"
    expected="$BEADS_DOLT_SERVER_HOST:$BEADS_DOLT_SERVER_PORT"
    grep -qx "parent=$expected" "$HOME/seen"
    grep -qx "child=$expected" "$HOME/seen"
    touch $out
  '';

  checks.grant-log-acl-runtime = pkgs.runCommand "test-dagu-grant-log-acl" {nativeBuildInputs = [pkgs.acl];} ''
    set -euo pipefail
    d="$(mktemp -d)"
    mkdir -p "$d/logs/dag/dag-run_1_abc"
    printf 'step\n' > "$d/logs/dag/dag-run_1_abc/s.log"
    chmod 600 "$d/logs/dag/dag-run_1_abc/s.log"
    printf 'adhoc\n' > "$d/backup.log"
    chmod 600 "$d/backup.log"
    printf 'SECRET\n' > "$d/env"
    chmod 600 "$d/env"

    # The sandbox may lack ACL support; skip the runtime half only then.
    if ! setfacl -m "g:$(id -g):r" "$d/env" 2>/dev/null; then
      echo "ACLs unsupported on build filesystem; skipping" >&2
      touch $out
      exit 0
    fi
    setfacl -b "$d/env"

    DAGU_DIR="$d" LOG_GROUP="$(id -gn)" ${lib.getExe aclScript}

    getfacl -p "$d/logs/dag/dag-run_1_abc/s.log" | grep -q "^group:$(id -gn):r--"
    getfacl -p "$d/backup.log" | grep -q "^group:$(id -gn):r--"
    getfacl -p "$d" | grep -q "^group:$(id -gn):--x"
    # Secrets are never granted.
    ! getfacl -p "$d/env" | grep -q "^group:$(id -gn):"
    touch $out
  '';
}
