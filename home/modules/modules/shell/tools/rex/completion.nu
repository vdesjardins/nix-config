# Rex's script installs itself as the only external completer, so keep the
# previous one and use Rex's for `rex` alone.
let rex_previous_completer = $env.config.completions?.external?.completer?

source @rexCompletion@

$env.config.completions.external.completer = {|place|
    let spans = if ($place | describe | str starts-with "list") {
        $place
    } else {
        $place.command
    }

    if ($spans | get -o 0) == "rex" {
        do $rex_completer $place
    } else if $rex_previous_completer != null {
        do $rex_previous_completer $place
    }
}
