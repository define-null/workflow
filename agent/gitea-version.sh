#!/bin/bash
# Print the gitea-workflow build version: the workflow-repo commit this sandbox template was
# built from. The value lives in the shared lib (gitea-common.sh), stamped by build-template.sh
# at build time; running from an un-baked checkout reports 'unknown'.

set -euo pipefail

case "${1:-}" in
  -h|--help) echo "Usage: gitea-version   # workflow-repo commit this template was built from"; exit 0 ;;
esac

# Shared helpers (provides GITEA_WORKFLOW_VERSION). Baked lib path first; fall back to a copy
# beside this script when running from the repo checkout.
LIB="${GITEA_WORKFLOW_LIB:-/usr/local/lib/gitea-workflow/gitea-common.sh}"
[[ -r "$LIB" ]] || LIB="$(dirname "$0")/gitea-common.sh"
# shellcheck source=/dev/null
source "$LIB"

printf '%s\n' "${GITEA_WORKFLOW_VERSION:-unknown}"
