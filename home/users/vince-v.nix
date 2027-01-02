{pkgs, ...}: let
  mcpIdentity = "/home/vince/.config/passage/identities/mcp.agekey";
  printerName = "Brother-HL-3170CDW";
in {
  home = {
    username = "vince";
    homeDirectory = "/home/vince";
    stateVersion = "24.11";
  };

  # Switchblade records the clipboard instead. To get the rofi pickers back,
  # drop this line and `switchblade.clipboardHistory`.
  services.cliphist.enable = pkgs.lib.mkForce false;

  modules = {
    ai.agents = {
      antigravity.enable = true;
      codex.enable = true;
      claude-code.enable = true;
    };
    ai.mcp = {
      github = {
        passageIdentityFile = mcpIdentity;
        personalAccessTokenPassageEntry = "hosts/v/mcp/github/token";
      };
      grafana = {
        passageIdentityFile = mcpIdentity;
        grafanaServiceAccountTokenPassageEntry = "hosts/v/mcp/grafana/service-account-token";
      };
      home-assistant = {
        passageIdentityFile = mcpIdentity;
        tokenPassageEntry = "hosts/v/mcp/home-assistant/token";
      };
    };
    shell.tools = {
      atuin.sync.enable = true;
      gputaskman.enable = true;
      push-cache-key.signingKey.name = "cache-upload-v";
      leaf.enable = true;
      opentunnel.enable = true;
      terminal-browser = {
        enable = true;
        agentSkill.enable = true;
      };
      rex = {
        enable = true;
        server.tailscale = {
          enable = true;
          hostname = "rex-v";
          allowTailnetMembers = true;
          advertiseTags = ["tag:rex-v"];
        };
      };
    };
    desktop = {
      messaging.vesktop.enable = true;
      terminal.rex-rune.enable = true;
      video.isocast = {
        enable = true;
        mcp.enable = true;
      };
      tools = {
        darkline.enable = true;
        session-restore.enable = true;
        thunar.enable = true;
      };
      extensions = {
        switchblade = {
          enable = true;
          clipboardHistory.enable = true;
          settings = {
            auto_updates = false;
            "clipboard.encrypt" = true;
            "clipboard.link_previews" = false;
            "opencode.enabled" = false;
            "search.clipboard" = false;
            # Switchblade indexes synchronously at startup; traversing the rclone mount stalls the launcher.
            "search.file_ignore_patterns" = builtins.toJSON ["/home/vince/GoogleDrive/**"];
          };
        };
        switchblade-picker.enable = true;
        niri-window-switcher.enable = true;
        waybar = {
          aiUsage.enable = true;
          music.enable = true;
          printer = {
            enable = true;
            name = printerName;
          };
        };
        quickshell = {
          bar = {
            height = 60;
            widgets = {
              ai-usage.enable = true;
              printer = {
                enable = true;
                settings.name = printerName;
              };
              tray.settings = {
                iconSize = 22;
                spacing = 10;
              };
            };
          };
          theme = {
            fontSize = 17;
            iconSize = 20;
          };
        };
      };
    };
    services = {
      pi-roam = {
        enable = true;
        sandbox = {
          enable = true;
          stateDirectoryName = "pi-roam-restored";
        };
      };
      sqlite-backups = {
        enable = true;
        passagePrefix = "hosts/v/backups";
        passageIdentityFile = "/home/vince/.config/passage/identities/unattended.agekey";
        repositoryPrefix = "s3:s3.ca-east-006.backblazeb2.com/kube-backups-v/backups";
      };
      google-drive = {
        enable = true;
        passage.enable = true;
      };
    };
  };

  roles = {
    common.enable = true;
    vaults.enable = true;
    utils = {
      enable = true;
      tmux.shell = pkgs.nushell;
    };
    nixpkgs.enable = true;
    sync.enable = true;
    security.enable = true;
    multimedia.enable = true;

    dev = {
      languages.enable = true;
      datatools.enable = true;
      debugging.enable = true;
      profiling.enable = true;
    };

    ops = {
      aws.enable = true;
      container.enable = true;
      k8s.enable = true;
      networking.enable = true;
      bpf.enable = true;
    };

    ai = {
      tools = {
        enable = true;
        graphify.enable = false;
        open-code-review.enable = false;
        opencode = {
          daemon.enable = false;
          tailscale.enable = false;
        };
        skills = {
          officecli.enable = false; # Keep the CLI for occasional document work.
          skill-creator.enable = true;
          skill-reviewer.enable = true;
        };
        mcp = {
          grafana.grafanaUrl = "https://grafana.kube-stack.org";
          home-assistant = {
            enable = true;
            url = "https://home-assistant.kube-stack.org";
          };
          memory-service.enable = true;
          nixos.enable = false; # Disabled due to fastmcp/mcp version mismatch
        };
        pi = {
          settings.theme = "tokyo-night-storm";
        };
      };
    };

    desktop = {
      wallpapers.enable = true;
      browsers.enable = true;
      security.enable = true;
      extensions.enable = true;
      hyprland.enable = true;
      niri.enable = true;
      gaming.enable = true;
      productivity.enable = true;
      wifi.enable = true;
      messaging.enable = true;
      tools.enable = true;
      media.enable = true;
    };
  };
}
