{
  flake,
  lib,
  pkgs,
  ...
}: let
  enabledConfig = flake.homeConfigurations."vince@v".config;
  disabledViaRoleConfig =
    (flake.homeConfigurations."vince@v".extendModules {
      modules = [
        {
          roles.ai.tools.diagnose-crash.enable = false;
        }
      ];
    }).config;
  disabledViaModuleConfig =
    (flake.homeConfigurations."vince@v".extendModules {
      modules = [
        {
          modules.ai.tools.diagnose-crash.enable = lib.mkForce false;
        }
      ];
    }).config;
  withoutOpencodeConfig =
    (flake.homeConfigurations."vince@v".extendModules {
      modules = [
        {
          modules.ai.agents.opencode.enable = lib.mkForce false;
        }
      ];
    }).config;
  withCodexConfig =
    (flake.homeConfigurations."vince@v".extendModules {
      modules = [
        {
          modules.ai.agents.codex.enable = lib.mkForce true;
        }
      ];
    }).config;

  hasPkg = name: cfg:
    builtins.any (pkg: (pkg.pname or pkg.name or "") == name) cfg.home.packages;

  diagnoseBin = lib.getExe withCodexConfig.modules.ai.tools.diagnose-crash.package;
in {
  systems = ["x86_64-linux"];

  assertions = {
    enabled-by-default-on-vince-v = enabledConfig.modules.ai.tools.diagnose-crash.enable;
    enabled-installs-package = hasPkg "diagnose-crash" enabledConfig;
    no-background-daemon = !(enabledConfig.systemd.user.services ? "diagnose-crash");
    agents-self-register =
      (enabledConfig.modules.ai.tools.diagnose-crash.agents ? pi)
      && (enabledConfig.modules.ai.tools.diagnose-crash.agents ? claude)
      && (enabledConfig.modules.ai.tools.diagnose-crash.agents.opencode.command == "opencode2")
      && (enabledConfig.modules.ai.tools.diagnose-crash.agents.opencode.promptArgs == ["--prompt"]);
    disabling-agent-unregisters-it = !(withoutOpencodeConfig.modules.ai.tools.diagnose-crash.agents ? opencode);

    disabled-via-role-removes-package = !(hasPkg "diagnose-crash" disabledViaRoleConfig);
    disabled-via-role-preserves-other-ai-tools =
      disabledViaRoleConfig.modules.ai.tools.beads.enable
      && disabledViaRoleConfig.modules.ai.tools.ccusage.enable;

    disabled-via-module-removes-package = !(hasPkg "diagnose-crash" disabledViaModuleConfig);
  };

  checks.unit-tests = pkgs.runCommand "diagnose-crash-unit-tests" {} ''
    DIAGNOSE_CRASH_PY=${../diagnose-crash.py} \
      ${lib.getExe pkgs.python3} -m unittest discover -s ${./.} -p 'test_*.py' -v
    touch "$out"
  '';

  checks.cli-behavior = pkgs.runCommand "diagnose-crash-cli-behavior" {} ''
    set -euo pipefail

    work="$(mktemp -d)"
    trap 'rm -rf "$work"' EXIT
    mkdir -p "$work/bin"

    # Synthetic coredumpctl with a crash entry and a raw Storage path that must be stripped
    cat > "$work/coredumpctl-ok" <<'EOF'
    #!${pkgs.runtimeShell}
    if [ "$1" = "list" ]; then
      cat <<'LIST'
    TIME                            PID  UID  GID SIG     COREFILE EXE                         SIZE
    Sun 2026-12-13 11:00:00 EST   11111 1000  100 SIGSEGV present  /nix/store/aaa-old/bin/old  1.0M
    Sun 2026-12-13 12:00:00 EST   42424 1000  100 SIGSEGV present  /nix/store/bbb-foo/bin/foo  2.4M
    LIST
      exit 0
    fi
    if [ "$1" = "info" ]; then
      pid="$2"
      cat <<INFO
      PID: $pid (foo)
      UID: 1000 (vince)
      GID: 100 (users)
      Signal: 11 (SEGV)
      Timestamp: Sun 2026-12-13 12:00:00 EST (5min ago)
      Command Line: /nix/store/bbb-foo/bin/foo --demo
      Executable: /nix/store/bbb-foo/bin/foo
        Storage: /var/lib/systemd/coredump/core.foo.1000.abcdef.$pid.zst (present)
      Size on Disk: 2.4M
      Message: Process $pid (foo) of user 1000 dumped core.

        Stack trace of thread $pid:
        #0  0x00007f0000001234 crash_here (foo + 0x1234)
    INFO
      exit 0
    fi
    exit 1
    EOF
    chmod +x "$work/coredumpctl-ok"

    # Synthetic coredumpctl with no coredumps
    cat > "$work/coredumpctl-empty" <<'EOF'
    #!${pkgs.runtimeShell}
    echo "No coredumps found." >&2
    exit 1
    EOF
    chmod +x "$work/coredumpctl-empty"

    # Agent stubs that record invocation args (opencode registers command "opencode2")
    for cmd in claude codex opencode2 pi; do
      cat > "$work/bin/$cmd" <<EOF
    #!${pkgs.runtimeShell}
    printf '%s\n' "$cmd" > "$work/invoked-agent.txt"
    printf '%s\n' "\$*" > "$work/invoked-args.txt"
    EOF
      chmod +x "$work/bin/$cmd"
    done

    # 1. --dry-run with explicit PID strips Storage path and includes sanitized info
    dry_run_out="$(DIAGNOSE_COREDUMPCTL_BIN="$work/coredumpctl-ok" ${diagnoseBin} --dry-run 42424)"
    printf '%s\n' "$dry_run_out" | grep -Fq "PID: 42424 (foo)"
    printf '%s\n' "$dry_run_out" | grep -Fq "crash_here"
    if printf '%s\n' "$dry_run_out" | grep -Eq "Storage:|/var/lib/systemd/coredump"; then
      echo "ERROR: raw coredump Storage path leaked into prompt!" >&2
      exit 1
    fi

    # 2. --dry-run without PID selects the latest crash (42424)
    out_latest="$(DIAGNOSE_COREDUMPCTL_BIN="$work/coredumpctl-ok" ${diagnoseBin} --dry-run)"
    printf '%s\n' "$out_latest" | grep -Fq "PID: 42424 (foo)"

    # 3. Graceful message when no coredumps exist
    out_empty="$(DIAGNOSE_COREDUMPCTL_BIN="$work/coredumpctl-empty" ${diagnoseBin} --dry-run)"
    printf '%s\n' "$out_empty" | grep -Fq "No coredumps found."

    # 4. Default agent is pi
    rm -f "$work/invoked-agent.txt" "$work/invoked-args.txt"
    PATH="$work/bin:$PATH" DIAGNOSE_COREDUMPCTL_BIN="$work/coredumpctl-ok" \
      ${diagnoseBin} 42424
    test "$(cat "$work/invoked-agent.txt")" = "pi"
    grep -Fq "PID: 42424 (foo)" "$work/invoked-args.txt"
    if grep -Eq "Storage:|/var/lib/systemd/coredump" "$work/invoked-args.txt"; then
      echo "ERROR: raw coredump path passed to pi!" >&2
      exit 1
    fi

    # 5. --agent override (claude, codex, opencode) and DIAGNOSE_AGENT env var
    for agent in claude codex; do
      rm -f "$work/invoked-agent.txt" "$work/invoked-args.txt"
      PATH="$work/bin:$PATH" DIAGNOSE_COREDUMPCTL_BIN="$work/coredumpctl-ok" \
        ${diagnoseBin} --agent "$agent" 42424
      test "$(cat "$work/invoked-agent.txt")" = "$agent"
    done

    rm -f "$work/invoked-agent.txt" "$work/invoked-args.txt"
    PATH="$work/bin:$PATH" DIAGNOSE_COREDUMPCTL_BIN="$work/coredumpctl-ok" \
      ${diagnoseBin} --agent opencode 42424
    test "$(cat "$work/invoked-agent.txt")" = "opencode2"
    grep -Fq -- "--prompt" "$work/invoked-args.txt"

    rm -f "$work/invoked-agent.txt" "$work/invoked-args.txt"
    PATH="$work/bin:$PATH" DIAGNOSE_AGENT=codex DIAGNOSE_COREDUMPCTL_BIN="$work/coredumpctl-ok" \
      ${diagnoseBin} 42424
    test "$(cat "$work/invoked-agent.txt")" = "codex"

    # 6. Unsupported agent fails cleanly
    if DIAGNOSE_COREDUMPCTL_BIN="$work/coredumpctl-ok" ${diagnoseBin} --agent unknown --dry-run 42424 2>/dev/null; then
      echo "Expected unsupported agent to fail" >&2
      exit 1
    fi

    touch "$out"
  '';
}
