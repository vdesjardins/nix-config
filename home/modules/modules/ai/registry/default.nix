{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf mkOption types;
  cfg = config.modules.ai.registry;

  # Only a plain relative path of non-empty, non-dot segments may be joined
  # under a root; anything else could escape it or alias another destination.
  pathError = what: path: let
    segments = lib.splitString "/" path;
    bad = lib.filter (s: builtins.elem s ["" "." ".."]) segments;
  in
    if bad == []
    then null
    else "${what} `${path}` must be a relative path without empty, `.` or `..` segments";

  nameError = what: name:
    if lib.hasInfix "/" name
    then "${what} `${name}` must be a single path component"
    else pathError what name;

  bases = {
    home = config.home.homeDirectory;
    xdgConfig = config.xdg.configHome;
  };

  targets =
    lib.mapAttrsToList (id: t: {
      inherit id;
      inherit (t) base root directoryLinks recursive;
      abs = "${bases.${t.base}}/${t.root}";
      error = pathError "modules.ai.registry.targets.${id}.root" t.root;
    })
    cfg.targets;

  skills =
    lib.mapAttrsToList (id: s: {
      inherit id;
      inherit (s) name layout source recursive;
      error =
        if s.recursive && s.layout != "directory"
        then "modules.ai.registry.skills.${id}.recursive requires layout = \"directory\""
        else nameError "modules.ai.registry.skills.${id}.name" s.name;
    })
    cfg.skills;

  validTargets = lib.filter (t: t.error == null) targets;
  validSkills = lib.filter (s: s.error == null) skills;

  # A skill occupies <root>/<name> for either layout (a file skill is
  # <root>/<name>/SKILL.md), so comparing absolute slots also catches targets
  # that reach the same directory through different bases.
  installs =
    lib.concatMap (t:
      map (s: {
        inherit t s;
        slot = "${t.abs}/${s.name}";
      })
      validSkills)
    validTargets;

  bySlot = lib.groupBy (i: i.slot) installs;
  conflicts = lib.filterAttrs (_: group: lib.length (lib.unique (map (i: i.s.id) group)) > 1) bySlot;
  unique = lib.mapAttrsToList (_: group: lib.head group) bySlot;

  linksPerFile = i: i.s.recursive || (i.t.recursive && i.s.layout == "directory");

  # Skill roots that receive at least one skill must be real directories, not
  # symlinks left over from an earlier generation that linked the whole root.
  staleRoots = lib.unique (map (i: i.t.abs) unique);

  # Slots that may still hold the single directory link of an earlier
  # generation. Home Manager keeps such a link, because the path still exists in
  # the new generation, and then writes through it into the store.
  staleSlots = map (i: i.slot) (lib.filter (i: i.t.recursive && i.s.layout == "directory") unique);

  render = base:
    lib.listToAttrs (map (i:
        if i.t.directoryLinks
        then
          lib.nameValuePair "${i.t.root}/${i.s.name}" {
            source =
              if i.s.layout == "file"
              then
                pkgs.runCommand "installed-skill-document" {} ''
                  mkdir "$out"
                  cp ${lib.escapeShellArg "${i.s.source}"} "$out/SKILL.md"
                ''
              else i.s.source;
          }
        else
          lib.nameValuePair
          "${i.t.root}/${i.s.name}${lib.optionalString (i.s.layout == "file") "/SKILL.md"}"
          ({inherit (i.s) source;} // lib.optionalAttrs (linksPerFile i) {recursive = true;}))
      (lib.filter (i: i.t.base == base) unique));
in {
  imports = [./mcp.nix];

  options.modules.ai.registry = {
    enable = mkOption {
      type = types.bool;
      default = true;
      description = ''
        Render registered skills into registered agent targets and expose
        registered MCP servers to agents. Registration itself is inert: a skill
        is written only into a registered target, and each agent module renders
        MCP servers inside its own enable guard.
      '';
    };

    targets = mkOption {
      default = {};
      description = ''
        Agent skill discovery roots. An agent module registers its own root
        inside its enable guard, so a disabled agent receives nothing.
      '';
      type = types.attrsOf (types.submodule {
        options = {
          directoryLinks = mkOption {
            type = types.bool;
            default = false;
            description = "Install whole directory links for loaders that skip symlinked SKILL.md files.";
          };
          base = mkOption {
            type = types.enum ["home" "xdgConfig"];
            description = "Directory `root` is relative to: `$HOME` or `xdg.configHome`.";
          };
          root = mkOption {
            type = types.str;
            example = ".claude/skills";
            description = "Relative path of the directory that holds installed skills.";
          };
          recursive = mkOption {
            type = types.bool;
            default = false;
            description = ''
              Install every skill as a real directory of per-file links, for
              agents whose discovery does not enter symlinked directories.
            '';
          };
        };
      });
    };

    skills = mkOption {
      default = {};
      description = ''
        Skills to install into every registered target. A provider registers
        its own skills inside its enable guard, keyed by a provider-unique id.
      '';
      type = types.attrsOf (types.submodule ({name, ...}: {
        options = {
          name = mkOption {
            type = types.str;
            default = name;
            description = "Installed skill directory name.";
          };
          layout = mkOption {
            type = types.enum ["directory" "file"];
            default = "directory";
            description = ''
              `directory` links `source` as `<root>/<name>`; `file` links
              `source` as `<root>/<name>/SKILL.md`.
            '';
          };
          source = mkOption {
            type = types.path;
            description = "Store path of the skill directory, or of the SKILL.md file for the `file` layout.";
          };
          recursive = mkOption {
            type = types.bool;
            default = false;
            description = "Link a `directory` source as a real directory of per-file links.";
          };
        };
      }));
    };

    roots = mkOption {
      type = types.attrsOf types.str;
      readOnly = true;
      description = "Absolute path of each valid registered target root, for scanners and other consumers.";
    };
  };

  config = {
    modules.ai.registry.roots = lib.optionalAttrs cfg.enable (lib.listToAttrs (map (t: lib.nameValuePair t.id t.abs) validTargets));

    assertions = lib.optionals cfg.enable (
      map (x: {
        assertion = false;
        message = x.error;
      }) (lib.filter (x: x.error != null) (targets ++ skills))
      ++ lib.mapAttrsToList (slot: group: {
        assertion = false;
        message = "Conflicting skill registrations for ${slot}: providers ${lib.concatMapStringsSep ", " (id: "`${id}`") (lib.unique (map (i: i.s.id) group))} install the same name into the same directory. Rename one skill or register it for a different target.";
      })
      conflicts
    );

    home.activation = mkIf (cfg.enable && (staleRoots != [] || staleSlots != [])) {
      registrySkillDirectories = {
        after = [];
        before = ["checkLinkTargets"];
        data =
          lib.optionalString (staleRoots != []) ''
            for root in ${lib.escapeShellArgs staleRoots}; do
              if [[ -L $root && $(readlink -- "$root") == ${builtins.storeDir}/* ]]; then
                run rm $VERBOSE_ARG -- "$root"
                run mkdir -p $VERBOSE_ARG -- "$root"
              fi
            done
          ''
          + lib.optionalString (staleSlots != []) ''
            for slot in ${lib.escapeShellArgs staleSlots}; do
              if [[ -L $slot && $(readlink -- "$slot") == ${builtins.storeDir}/*-home-manager-files/* ]]; then
                run rm $VERBOSE_ARG -- "$slot"
              fi
            done
          '';
      };
    };

    home.file = mkIf cfg.enable (render "home");
    xdg.configFile = mkIf cfg.enable (render "xdgConfig");
  };
}
