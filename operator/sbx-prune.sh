#!/bin/bash
# Remove all stopped sbx sandboxes — the leftovers from finished `new-agent.sh` agents.

set -euo pipefail
SELF="$(basename "$0")"   # named here so the ERR trap needn't run a command (which resets $?)
trap 'echo "$SELF: unexpected failure at line $LINENO (exit $?)" >&2' ERR

usage() {
  cat <<'EOF'
Remove every stopped sbx sandbox (running ones are left alone).

Usage: sbx-prune.sh
  Handy after `new-agent.sh`/`wf new` sessions end — they leave stopped sandboxes behind.
EOF
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac

command -v sbx >/dev/null 2>&1 || { echo "$SELF needs the sbx CLI on PATH." >&2; exit 1; }

found=0
# Process substitution (not a pipe) so `found` survives past the loop.
while read -r sbx_id; do
  [[ -n "$sbx_id" ]] || continue
  found=1
  echo "Removing stopped sbx: $sbx_id"
  sbx rm -f "$sbx_id"
done < <(sbx list | awk '$0 ~ /stopped/ {print $1}')

[[ "$found" == 1 ]] || echo "No stopped sandboxes to remove."
