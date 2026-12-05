{lib}: {
  catalog,
  selections,
}: let
  lookup = collection: name:
    if !(builtins.hasAttr collection catalog)
    then throw "Unknown skill collection '${collection}'. Available: ${lib.concatStringsSep ", " (builtins.attrNames catalog)}"
    else if !(builtins.hasAttr name catalog.${collection})
    then throw "Unknown skill '${collection}.${name}'. Available: ${lib.concatStringsSep ", " (builtins.attrNames catalog.${collection})}"
    else catalog.${collection}.${name};

  entry = collection: name: {
    key = [collection name];
    inherit collection name;
    spec = lookup collection name;
  };

  resolved = builtins.genericClosure {
    startSet = lib.concatLists (lib.mapAttrsToList (collection: names: map (entry collection) names) selections);
    operator = item: map (entry item.collection) (item.spec.requires or []);
  };
  unknownCollections = builtins.filter (name: !(builtins.hasAttr name catalog)) (builtins.attrNames selections);
  names = map (item: item.name) resolved;
  duplicates = lib.unique (builtins.filter (name: builtins.length (builtins.filter (other: name == other) names) > 1) names);
in
  # Force every lookup, including a leaf whose dependencies are empty.
  if unknownCollections != []
  then throw "Unknown skill collections: ${lib.concatStringsSep ", " unknownCollections}. Available: ${lib.concatStringsSep ", " (builtins.attrNames catalog)}"
  else
    builtins.deepSeq resolved (
      if duplicates != []
      then throw "Skill collections have duplicate discovery names: ${lib.concatStringsSep ", " duplicates}. Select only one provider per name."
      else resolved
    )
