# Shared by the Rex picker (Python `re`), herdr-tiny-fingers (Rust `regex`) and
# the herdr-app mod (JavaScript), so keep every expression valid in all three: no
# lookarounds or POSIX classes. A `match` group limits what is copied.
# `ignoreLineBreaks` only affects herdr-tiny-fingers.
{lib, ...}: let
  pattern = name: regex: {
    inherit name regex;
    ignoreLineBreaks = true;
  };
  # Anchored to a line, so herdr must not join wrapped rows first.
  linePattern = name: regex: {
    inherit name regex;
    ignoreLineBreaks = false;
  };
  quoted = name: quote:
    linePattern name "(?:^|[\\s=(\\[{:,])${quote}(?P<match>[^${quote}\\n]{2,})${quote}";
in {
  quickSelectPatterns = [
    (pattern "url" "(?:https?://|git@|git://|ssh://|ftp://|file:///)[^\\s()\"'`<>]+")
    (linePattern "git-status" "(?:modified|deleted|deleted by us|new file): +(?P<match>.+)")
    (linePattern "git-status-branch" "Your branch is up to date with '(?P<match>[^']*)'")
    (linePattern "diff" "(?:---|\\+\\+\\+) [ab]/(?P<match>.*)")
    (quoted "double-quoted" "\"")
    (quoted "single-quoted" "'")
    (quoted "backquoted" "`")
    (pattern "path" "(?:[.\\w~$@-]+)?(?:/[.\\w@+-]+)+/?")
    (pattern "uuid" "[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")
    (pattern "ipv4" "\\d{1,3}\\.\\d{1,3}\\.\\d{1,3}\\.\\d{1,3}")
    (pattern "ipv6" "(?:[0-9a-fA-F]{1,4}:){7}[0-9a-fA-F]{1,4}|(?:[0-9a-fA-F]{1,4}:){1,7}:(?:[0-9a-fA-F]{1,4}(?::[0-9a-fA-F]{1,4}){0,6})?")
    (pattern "kubernetes-resource" "(?:pod|deployment|deploy|service|svc|statefulset|daemonset|replicaset|job|cronjob|configmap|secret|namespace|node|ingress)(?:\\.[a-z0-9.]+)?/[a-z0-9][a-z0-9.-]*")
    (pattern "kubernetes-pod" "[a-z][a-z0-9-]*[a-z0-9]-[bcdfghjklmnpqrstvwxz2456789]{5,10}-[bcdfghjklmnpqrstvwxz2456789]{5}")
    (pattern "hex" "0x[0-9a-fA-F]+")
    # Also covers sha256 digests.
    (pattern "sha" "[0-9a-f]{7,128}")
    (pattern "number" "[0-9]{4,}")
  ];

  quickSelectPatternType = lib.types.submodule {
    options = {
      name = lib.mkOption {type = lib.types.str;};
      regex = lib.mkOption {type = lib.types.str;};
      ignoreLineBreaks = lib.mkOption {
        type = lib.types.bool;
        default = true;
      };
    };
  };
}
