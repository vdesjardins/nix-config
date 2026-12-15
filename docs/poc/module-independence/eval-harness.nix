# Non-production PoC: Differential Nix evaluation harness for Home Manager module independence.
# Uses home-manager's homeManagerConfiguration + extendModules (nixpkgs lib.evalModules)
# to compare normalized observable outputs across baseline, enabled, and disabled states.
{
  flake,
  system ? "x86_64-linux",
}: let
  pkgs = flake.inputs.nixpkgs.legacyPackages.${system};
  inherit (flake.inputs.nixpkgs) lib;
  inherit (flake.inputs.home-manager.lib) homeManagerConfiguration;

  baseHomeModule = {
    home = {
      username = "independence-poc";
      homeDirectory = "/home/independence-poc";
      stateVersion = "24.11";
    };
  };

  # Project a Home Manager config onto a normalized, JSON-serializable observable surface.
  # Avoids naive whole-config comparison (functions, unforced thunks, derivation store paths).
  projectObservables = cfg: extraProjection: let
    pkgNames = builtins.sort builtins.lessThan (
      map (p: lib.getName p) (cfg.home.packages or [])
    );
    # Filter to enabled entries in programs/services that expose an `enable` bool.
    # Guard each attribute with tryEval because Home Manager includes removed/renamed
    # options whose top-level thunks throw when forced.
    enabledNames = attrs:
      builtins.sort builtins.lessThan (
        builtins.attrNames (
          lib.filterAttrs (
            _: v: let
              res = builtins.tryEval (builtins.isAttrs v && (v.enable or false) == true);
            in
              res.success && res.value
          )
          attrs
        )
      );
    sortedAttrNames = attrs: builtins.sort builtins.lessThan (builtins.attrNames attrs);
    # Force file text/source thunks for xdg.configFile entries so implicit file reads
    # fail during evaluation rather than remaining lazy.
    xdgConfigFiles = builtins.sort builtins.lessThan (
      map (
        name: let
          entry = cfg.xdg.configFile.${name};
          _ = builtins.seq (entry.source or entry.text or null) null;
        in
          builtins.seq _ name
      ) (builtins.attrNames (cfg.xdg.configFile or {}))
    );
    base = {
      packages = pkgNames;
      systemdServices = sortedAttrNames (cfg.systemd.user.services or {});
      inherit xdgConfigFiles;
      homeFiles = sortedAttrNames (cfg.home.file or {});
      enabledPrograms = enabledNames (cfg.programs or {});
      enabledServices = enabledNames (cfg.services or {});
    };
  in
    base // (extraProjection cfg);

  # Compute per-field diffs between two observable projections.
  diffObservables = expected: actual: let
    keys = lib.unique ((builtins.attrNames expected) ++ (builtins.attrNames actual));
    diffs = builtins.filter (x: x != null) (map (
        k: let
          exp = expected.${k} or [];
          act = actual.${k} or [];
          added = lib.subtractLists exp act;
          removed = lib.subtractLists act exp;
        in
          if added == [] && removed == []
          then null
          else {
            field = k;
            inherit added removed;
          }
      )
      keys);
  in
    diffs;

  mkBaseConfig = modules:
    homeManagerConfiguration {
      inherit pkgs lib;
      extraSpecialArgs = {
        inherit (flake) inputs;
        my-packages = flake.packages.${system};
      };
      modules = [baseHomeModule] ++ modules;
    };

  # Evaluate a single reusable module under:
  # 1. emptyBaseline (only explicitDeps, without target module)
  # 2. baseline (target module imported, enable = false)
  # 3. enabled (target module enable = true + extraEnableConfig)
  # 4. disabled (enabled extended with enable = lib.mkForce false)
  checkModule = {
    name,
    module,
    optionPath,
    explicitDeps ? [],
    extraEnableConfig ? {},
    extraProjection ? (_: {}),
  }: let
    emptyBaseline = mkBaseConfig explicitDeps;
    baseline = mkBaseConfig (explicitDeps ++ [module]);
    enablePatch = lib.recursiveUpdate (lib.setAttrByPath (optionPath ++ ["enable"]) true) extraEnableConfig;
    disablePatch = lib.setAttrByPath (optionPath ++ ["enable"]) (lib.mkForce false);

    enabled = baseline.extendModules {modules = [enablePatch];};
    disabled = enabled.extendModules {modules = [disablePatch];};

    # Safely force an observable projection, catching evaluation errors (e.g. missing attrs).
    evalSurface = home:
      builtins.tryEval (
        let
          surface = projectObservables home.config extraProjection;
        in
          builtins.deepSeq surface surface
      );

    emptyRes = evalSurface emptyBaseline;
    baseRes = evalSurface baseline;
    enabledRes = evalSurface enabled;
    disabledRes = evalSurface disabled;

    evalErrors =
      (lib.optional (!emptyRes.success) "emptyBaseline failed to evaluate")
      ++ (lib.optional (!baseRes.success) "baseline (enable=false) failed to evaluate in isolation")
      ++ (lib.optional (!enabledRes.success) "enabled (enable=true) failed to evaluate in isolation (possible undeclared cross-module or generated-file dependency)")
      ++ (lib.optional (!disabledRes.success) "disabled (enable=mkForce false) failed to evaluate");

    noopDiffs =
      if emptyRes.success && baseRes.success
      then diffObservables emptyRes.value baseRes.value
      else [];

    disableDiffs =
      if baseRes.success && disabledRes.success
      then diffObservables baseRes.value disabledRes.value
      else [];

    violations =
      (map (msg: {
          rule = "ISOLATION_EVAL";
          message = msg;
        })
        evalErrors)
      ++ (map (d: {
          rule = "NOOP_WHEN_DISABLED";
          message = "Module leaks into '${d.field}' when disabled (added: ${builtins.toJSON d.added}, removed: ${builtins.toJSON d.removed})";
        })
        noopDiffs)
      ++ (map (d: {
          rule = "CLEAN_DISABLE";
          message = "Disabling module leaves residual state in '${d.field}' (added: ${builtins.toJSON d.added}, removed: ${builtins.toJSON d.removed})";
        })
        disableDiffs);
  in {
    inherit name;
    ok = violations == [];
    inherit violations;
  };
in {
  inherit checkModule projectObservables diffObservables;
}
