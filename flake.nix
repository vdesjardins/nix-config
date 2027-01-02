{
  description = "VinceD's dotfiles flake";

  inputs = {
    # Packages
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    nixpkgs-2605.url = "github:nixos/nixpkgs/nixos-26.05";
    master.url = "github:nixos/nixpkgs/master";
    supported-systems.url = "path:./systems";

    # System
    nix-darwin.url = "github:LnL7/nix-darwin";
    nix-darwin.inputs.nixpkgs.follows = "nixpkgs";
    home-manager.url = "github:nix-community/home-manager";
    home-manager.inputs.nixpkgs.follows = "nixpkgs";

    # hardware
    nixos-hardware.url = "github:NixOS/nixos-hardware/master";

    # Others
    nur.url = "github:nix-community/NUR";
    nur.inputs.nixpkgs.follows = "nixpkgs";
    nix-index-database.url = "github:Mic92/nix-index-database";
    nix-index-database.inputs.nixpkgs.follows = "nixpkgs";
    neovim-nightly.url = "github:nix-community/neovim-nightly-overlay";
    nixos-generators = {
      url = "github:nix-community/nixos-generators";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    pre-commit-hooks.url = "github:cachix/pre-commit-hooks.nix";
    pre-commit-hooks.inputs.nixpkgs.follows = "nixpkgs";
    tmux-tokyo-night.url = "github:/fabioluciano/tmux-tokyo-night";
    tmux-tokyo-night.flake = false;

    ghostty = {
      url = "github:ghostty-org/ghostty";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        systems.follows = "supported-systems";
      };
    };

    nixvim = {
      url = "github:nix-community/nixvim";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        systems.follows = "supported-systems";
      };
    };

    try.url = "github:tobi/try";
    try.inputs.nixpkgs.follows = "nixpkgs";

    opencode.url = "github:sst/opencode";

    hunk = {
      url = "github:modem-dev/hunk";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        systems.follows = "supported-systems";
        bun2nix.inputs.systems.follows = "supported-systems";
        bun2nix.inputs.treefmt-nix.inputs.nixpkgs.follows = "nixpkgs-2605";
      };
    };

    llamacpp.url = "github:ggml-org/llama.cpp";
    llamacpp.inputs.nixpkgs.follows = "nixpkgs";

    llm-agents = {
      url = "github:numtide/llm-agents.nix";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        systems.follows = "supported-systems";
      };
    };

    hex = {
      url = "github:anomalyco/hex";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
    };

    pi = {
      url = "github:earendil-works/pi/v1.12.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    fff = {
      url = "github:dmtrKovalenko/fff";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        flake-utils.inputs.systems.follows = "supported-systems";
        rust-overlay.follows = "rust-overlay";
        zig-overlay.inputs.systems.follows = "supported-systems";
      };
    };

    gputaskman = {
      url = "github:shanselman/gputaskman/v0.9.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    rex = {
      url = "https://pkgs.superlogical.com/rex/nix/preview.tar.gz";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    leaf = {
      url = "github:DeepanshuMishraa/leaf/v0.22.3";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    rex-rune = {
      url = "github:shuv1337/rex-rune/v0.24.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    darkline = {
      url = "github:anomalyco/darkline/v1.10.7";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # languages
    rust-overlay.url = "github:oxalica/rust-overlay";
    rust-overlay.inputs.nixpkgs.follows = "nixpkgs";

    # neovim plugins
    blink-cmp.url = "github:Saghen/blink.cmp";
    blink-cmp.inputs.nixpkgs.follows = "nixpkgs";
    mcp-hub.url = "github:ravitemer/mcp-hub";
    mcp-hub-nvim.url = "github:ravitemer/mcphub.nvim";
  };

  outputs = {
    nix,
    nixpkgs,
    pre-commit-hooks,
    self,
    supported-systems,
    ...
  } @ inputs: let
    inherit (lib.attrsets) genAttrs;

    allSystems = import supported-systems;
    linux64BitSystems = lib.filter (lib.hasSuffix "-linux") allSystems;

    forAllSupportedSystems = genAttrs allSystems;

    pkgsConfig = {
      allowUnfree = true;
      allowUnsupportedSystem = true;
      allowBroken = true;
      # Home Manager still builds a GTK2 input-method cache for Fcitx5.
      # WAITING(home-manager): drop this handler once that unconditional dependency is removed.
      problems.handlers."gtk+".broken = "ignore";
      # contentAddressedByDefault = true;

      permittedInsecurePackages = [
        "electron-39.8.10"
      ];
    };

    mkOverlays = p: self.lib.mapModulesRecursive p (o: import o inputs);
    mkOverlays' = p: lib.attrsets.attrValues (mkOverlays p);
    mkChildOverlays = name: final: _prev: {
      ${name} = import inputs.${name} {
        system = final.stdenv.hostPlatform.system;
        config = pkgsConfig;
        overlays = mkOverlays' ./overlays/${name};
      };
    };

    myPackages = pkgs:
      lib.packagesFromDirectoryRecursive {
        inherit (pkgs) callPackage;
        directory = ././packages;
      };

    myOverlays =
      {
        master = mkChildOverlays "master";
      }
      // (mkOverlays ./overlays/nixpkgs);

    mkPkgs = pkgs: system:
      import pkgs {
        inherit system;
        overlays = lib.attrsets.attrValues myOverlays;
        config = pkgsConfig;
      };

    pkgs = genAttrs allSystems (mkPkgs nixpkgs);
    isolation = forAllSupportedSystems (system:
      import ./checks/module-independence-sweep.nix {
        flake = self;
        pkgs = pkgs.${system};
        inherit system;
      });

    lib = inputs.nixpkgs.lib.extend (final: prev: {
      my = import ./lib {
        inherit pkgs inputs;
        inherit (pkgs) system;
        lib = final;
        my-packages = self.packages;
      };
    });
  in {
    lib =
      lib.my
      // {
        isolationResults = system: isolation.${system}.results;
        isolationGroups = system: isolation.${system}.batches;
      };

    darwinConfigurations = import ./hosts/systems/darwin.nix {inherit lib;};

    nixosConfigurations = import ./hosts/systems/linux.nix {inherit lib;};

    homeConfigurations = import ./home/config {
      inherit lib;
    };

    homeModules = {
      default = {
        imports = self.lib.mapModulesRecursive' ./home/modules (f: f);
      };
      inherit (inputs.nixvim.homeModules) nixvim;
    };

    packages =
      builtins.foldl'
      (acc: value: (nixpkgs.lib.recursiveUpdate acc value)) {} [
        (forAllSupportedSystems (
          system:
            (myPackages pkgs.${system})
            // (lib.optionalAttrs (builtins.elem system linux64BitSystems) {
              vmBuilderImage = import ./hosts/modules/linux/containers/vm-builder.nix {
                inherit nixpkgs nix system;
                crossSystem = system;
              };
            })
        ))
      ];

    devShells = forAllSupportedSystems (system: let
      flakeReleaseUpdater = pkgs.${system}.python3.withPackages (ps: [
        ps.google-re2
        ps.hypothesis
        ps.jsonschema
        ps.pytest
        ps.tree-sitter
      ]);
    in {
      default = pkgs.${system}.mkShell {
        inherit (self.checks.${system}.pre-commit-check) shellHook;
        packages = [
          # Keep the stdenv Bash (no Readline) from shadowing interactive Bash.
          # Otherwise Starship's Bash prompt prints literal \[ and \] markers.
          pkgs.${system}.bashInteractive
          flakeReleaseUpdater
          pkgs.${system}.nix-update
          pkgs.${system}.nushell
        ];
        TREE_SITTER_NIX_GRAMMAR = "${pkgs.${system}.tree-sitter-grammars.tree-sitter-nix}/parser";
        FLAKE_RELEASE_UPDATER = "${flakeReleaseUpdater}/bin/python3";
      };
    });

    checks = forAllSupportedSystems (
      system: let
        # Use only custom packages from ./packages directory
        customPackages = myPackages pkgs.${system};

        # Filter packages that have passthru.tests
        packagesWithTests =
          lib.filterAttrs
          (name: pkg: pkg ? passthru.tests)
          customPackages;

        # Build a flat set of test checks
        testsAttrs =
          lib.concatMapAttrs
          (
            pkgName: pkg:
              lib.mapAttrs'
              (testName: testDrv: lib.nameValuePair "packages-${pkgName}-${testName}" testDrv)
              pkg.passthru.tests
          )
          packagesWithTests;
      in
        {
          pre-commit-check = pre-commit-hooks.lib.${system}.run {
            src = ./.;
            hooks = {
              actionlint.enable = true;
              alejandra.enable = true;
              editorconfig-checker.enable = true;
              eslint.enable = true;
              nixf-tidy = import ./checks/nixf-tidy.nix {
                inherit lib;
                pkgs = pkgs.${system};
              };
              module-independence = import ./checks/module-independence.nix {
                pkgs = pkgs.${system};
              };
              isolated-modules = {
                enable = true;
                name = "isolated Home Manager modules";
                files = "^(home/modules/modules/|checks/(isolated-modules\\.py|module-independence-(eval|sweep)\\.nix)$)";
                require_serial = true;
                entry = "${pkgs.${system}.python3}/bin/python3 ${./checks/isolated-modules.py} ${system}";
              };
              module-test-harness = import ./checks/module-test-harness.nix {
                pkgs = pkgs.${system};
              };
              beads-config = import ./checks/beads-config.nix {
                pkgs = pkgs.${system};
              };
              private-leaks = import ./checks/private-leaks.nix {
                pkgs = pkgs.${system};
              };
              project-skills = import ./checks/project-skills.nix {
                pkgs = pkgs.${system};
              };
              quickshell-qml-lint = {
                enable = lib.hasSuffix "linux" system;
                name = "lint Quickshell QML";
                files = "^home/modules/modules/desktop/extensions/quickshell/shell/";
                pass_filenames = false;
                # qmllint resolves types across files, so always lint the whole tree.
                entry = "${lib.getExe (import ./checks/qml-lint.nix {pkgs = pkgs.${system};})} home/modules/modules/desktop/extensions/quickshell/shell";
              };
              kanata-layout = {
                enable = true;
                name = "Validate Miryoku Kanata layout";
                entry = "${lib.getExe pkgs.${system}.kanata} --check --cfg";
                files = "^home/modules/modules/darwin/kanata/kanata\\.kbd$";
              };
              prettier.enable = true;
              ruff.enable = true;
              ruff-format.enable = true;
              statix.enable = true;
              stylua.enable = true;
              shellcheck.enable = true;
              shfmt.enable = true;
              ripsecrets.enable = true;
              check-hidden-unicode = {
                enable = true;
                name = "check-hidden-unicode";
                description = "Detect Unicode bidi controls (Trojan Source) and invisible smuggling characters";
                types = ["text"];
                entry = toString (pkgs.${system}.writers.writePython3 "check-hidden-unicode" {} ''
                  import sys

                  BIDI = set(range(0x202A, 0x202F)) | set(range(0x2066, 0x206A))
                  TAGS = set(range(0xE0000, 0xE0080))
                  INVISIBLE = {0x200B, 0x200C, 0x2060, 0xFEFF}
                  FORBIDDEN = BIDI | TAGS | INVISIBLE

                  failed = False
                  for path in sys.argv[1:]:
                      try:
                          text = open(path, encoding="utf-8", errors="replace").read()
                      except OSError as exc:
                          print(f"{path}: failed to read file: {exc}")
                          failed = True
                          continue
                      for lineno, line in enumerate(text.splitlines(), 1):
                          for ch in line:
                              if ord(ch) in FORBIDDEN:
                                  print(f"{path}:{lineno}: forbidden Unicode U+{ord(ch):04X}")
                                  failed = True
                                  break
                  sys.exit(1 if failed else 0)
                '');
              };
              commitizen = {
                enable = true;
                package = pkgs.${system}.commitizen.overrideAttrs (old: {
                  disabledTests = (old.disabledTests or []) ++ ["test_invalid_command"];
                });
              };
              rumdl.enable = true;
              push-cache = {
                # Push closures built on the host platform for the corresponding CI job.
                enable = builtins.elem system ["x86_64-linux" "aarch64-darwin"];
                name = "push CI closures to the binary cache";
                entry = "${self.packages.${system}.push-cache}/bin/push-cache --best-effort .#checks.${system}.module-tests";
                stages = ["pre-push"];
                always_run = true;
                pass_filenames = false;
                # prek hides the output, and so the warnings, of passing hooks.
                verbose = true;
              };
              skillspector-local-skills = import ./checks/skillspector-local-skills.nix {
                inherit lib;
                pkgs = pkgs.${system};
                skillspector = self.packages.${system}.skillspector;
              };
            };
            package = pkgs.${system}.prek;
          };
        }
        // (import ./checks/module-tests.nix {inherit lib;}).mkChecks {
          root = ./.;
          flake = self;
          pkgs = pkgs.${system};
          inherit system;
        }
        // isolation.${system}.checks
        // testsAttrs
        // lib.optionalAttrs (system == "aarch64-darwin") {
          darwin-dev-mac = self.darwinConfigurations.dev-mac.system;
        }
    );
  };
}
