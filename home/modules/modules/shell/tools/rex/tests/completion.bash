set -eu
# shellcheck source=/dev/null
source "$1/share/bash-completion/bash_completion"
# shellcheck source=/dev/null
source "$2/share/bash-completion/completions/rex.bash"

# compopt only works while readline is completing.
compopt() { :; }

COMP_WORDS=(rex compl)
COMP_CWORD=1
COMP_LINE="rex compl"
COMP_POINT=${#COMP_LINE}
COMP_TYPE=9
__start_rex rex compl rex
[[ ${COMPREPLY[*]} == *completion* ]]
