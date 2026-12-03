#!/bin/bash
# CI wrapper around build.sh using deterministic artifact zip naming.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

MODEL=""
args=("$@")
for ((i = 0; i < ${#args[@]}; i++)); do
    if [[ "${args[$i]}" == "-m" || "${args[$i]}" == "--model" ]]; then
        if (( i + 1 < ${#args[@]} )); then
            MODEL="${args[$((i + 1))]}"
        fi
        break
    fi
done

if [[ -n "$MODEL" ]]; then
    export ZIP_NAME="ExtremeKRNL-Nexus-${MODEL}.zip"
fi

exec "$SCRIPT_DIR/build.sh" "$@"
