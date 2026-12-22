#!/usr/bin/env bash
# Dagu creates logs 0600, so a default ACL cannot make them readable: the
# create mode zeroes the ACL mask. setfacl -m recomputes the mask instead.
set -euo pipefail

dagu_dir=${DAGU_DIR:?}
group=${LOG_GROUP:?}

[ -d "$dagu_dir/logs" ] || exit 0

# Traverse-only on the data dir: env and discord.env stay 0600 and unlisted.
setfacl -m "g:$group:--x" "$dagu_dir"
setfacl -R -m "g:$group:rX" "$dagu_dir/logs"
find "$dagu_dir" -maxdepth 1 -type f -name '*.log' -exec setfacl -m "g:$group:r" {} +
