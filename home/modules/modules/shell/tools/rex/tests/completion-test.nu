let completer = $env.config.completions.external.completer
let values = (do $completer ["rex" "compl"] | get value)
if "completion" not-in $values { error make {msg: $"rex completion missing: ($values)"} }
if (do $completer ["git" ""]) != ["previous"] { error make {msg: "previous completer lost"} }
