#!/usr/bin/env nu

const EXPERIMENTAL_FEATURES = "nix-command flakes ca-derivations"
const REPO_ROOT = (path self | path dirname)

def "main hm apply" [] {
    main hm generate
	./result/activate
}

# build current user
def "main hm generate" [] {
    let node = (uname | get nodename)
	nix build $"./#homeConfigurations.($env.USER)@($node).activationPackage"
}

# build current system
def "main host generate" [] {
	if (uname | get operating-system) == "Darwin" {
		nix run nix-darwin -- build --flake $".#(uname | get nodename)"
	} else {
		sudo nixos-rebuild build --flake $".#(uname | get nodename)"
	}
}

# update fixed derivations versions
def "main nix-update" [
	...packages: string
] {
	let pkgs_latest = [
		"english-words", "kubectl-aliases", "lscolors", "tinted-fzf",
		"mcp-proxy",
		"pi-tokyo-night-storm", "skill-creator",
		"tinted-jjui", "tmux-mcp", "vimPlugins-markdown-toc-nvim",
		"officecli-skills", "parallel-agent-skills", "pstack-skills", "pi-telegram", "pi-files-widget",
		"pi-markdown-preview", "skill-tmux", "skill-reviewer",
		# The servers monorepo's release tags belong to individual packages.
		"mcp-server-git", "mcp-server-sequential-thinking", "ketall", "writing-skills",
		"git-mcp",
		"vimPlugins-kcl", "vimPlugins-codecompanion-history",
		"vimPlugins-blink-emoji", "vimPlugins-blink-copilot",
		"vimPlugins-blink-cmp-dictionary", "vimPlugins-noice-nvim",
		"vimPlugins-blink-cmp-yanky", "vimPlugins-smart-splits-backend-tmux"]

    let flake_path = pwd
	let pkgs_to_update = if ($packages | length) > 0 {
		$packages
	} else {
		nix eval --impure --expr $"
		let
		  inherit \(builtins\) getFlake;
		  currentSystem = builtins.currentSystem;
		  flake = getFlake \"($flake_path)\";
		in
		builtins.toJSON \(builtins.attrNames \(flake.lib.flattenAttrs' flake.outputs.packages.${currentSystem}\)\)" --raw | from json
	}

	# Local-source packages do not have upstream releases.
	# pi-roam follows the pi flake input.
	# blood follows switchblade's pinned toolchain version.
	# herdr-tiny-fingers reads pane contents, so it is bumped by hand after review.
	let skipped = ["kubectl-helpers", "vmBuilderImage", "skill-flux", "skill-land-it", "skill-timewarrior-efficient-entry", "desktop-session-restore", "desktop-session-restore-firefox-extension", "mcp-home-assistant", "push-cache", "agent-state-backup", "passage-env", "herdr-tiny-fingers", "pi-roam", "rex-app", "blood", "switchblade-picker-helper", "switchblade-picker-plugin", "vimPlugins-smart-splits-backend-rex"]
	let results = $pkgs_to_update | where { |package| $package not-in $skipped } | each { |package|
		print $"Updating package: ($package)"
        try {
          let output = if $package == "playwright-mcp" {
              nix-update --flake --generate-lockfile $package --version-regex '^v([0-9.]+)$'
          } else if $package == "openshell" {
              nix-update --flake --generate-lockfile $package --use-github-releases
          } else if $package in $pkgs_latest {
              nix-update --flake --generate-lockfile $package --version=branch
          } else {
              nix-update --flake --generate-lockfile $package
          }
          print $output
          {package: $package, success: true}
        } catch { |err|
          print -e $"Failed to update ($package): ($err.msg)"
          {package: $package, success: false}
        }
	}
	let failed = $results | where success == false | get package
	if ($failed | is-not-empty) {
		error make {msg: $"Package updates failed: ($failed | str join ', ')"}
	}
}

# discover, plan (dry-run), or apply stable-release upgrades for GitHub flake inputs
def --wrapped "main flake-release-update" [
	...args: string
] {
	let python_bin = ($env.FLAKE_RELEASE_UPDATER? | default "python3")
	let python_available = if ($python_bin | str contains "/") {
		($python_bin | path exists)
	} else {
		(which $python_bin | is-not-empty)
	}
	if not $python_available {
		print -e $"error: '($python_bin)' not found. Run via 'nix develop -c ./infra.nu flake-release-update ...'."
		exit 1
	}

	let updater_dir = ($REPO_ROOT | path join "scripts" "flake-release-updater")
	if not ($updater_dir | path exists) {
		print -e $"error: flake-release-updater directory not found at ($updater_dir)"
		exit 1
	}

	with-env {
		PYTHONPATH: $updater_dir
		FLAKE_RELEASE_UPDATER_DEFAULT_ROOT: $REPO_ROOT
	} {
		^$python_bin -P -s -m flake_release_updater ...$args
	}
	exit $env.LAST_EXIT_CODE
}

def main [] {}
