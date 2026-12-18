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
      homeDirectory =
        if pkgs.stdenv.hostPlatform.isDarwin
        then "/Users/independence-poc"
        else "/home/independence-poc";
      stateVersion = "24.11";
    };
  };

  projectObservables = cfg: extraProjection: let
    pkgNames = builtins.sort builtins.lessThan (
      map (p: lib.getName p) (cfg.home.packages or [])
    );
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

  observe = extraProjection: home: let
    surface = projectObservables home.config extraProjection;
  in
    builtins.tryEval (builtins.deepSeq surface surface);

  emptySurface = deps: extraProjection: observe extraProjection (mkBaseConfig deps);

  checkModule = {
    name,
    module,
    optionPath,
    explicitDeps ? [],
    extraEnableConfig ? {},
    extraProjection ? (_: {}),
    emptyRes ? emptySurface explicitDeps extraProjection,
  }: let
    baseline = mkBaseConfig (explicitDeps ++ [module]);
    enablePatch = lib.recursiveUpdate (lib.setAttrByPath (optionPath ++ ["enable"]) true) extraEnableConfig;
    disablePatch = lib.setAttrByPath (optionPath ++ ["enable"]) (lib.mkForce false);

    enabled = baseline.extendModules {modules = [enablePatch];};
    disabled = enabled.extendModules {modules = [disablePatch];};

    evalSurface = phase: home:
      builtins.addErrorContext "${name}: evaluating ${phase} observable surface" (observe extraProjection home);

    baseRes = evalSurface "baseline" baseline;
    enabledRes = evalSurface "enabled" enabled;
    disabledRes = evalSurface "disabled" disabled;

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
  inherit checkModule projectObservables diffObservables emptySurface;
}
