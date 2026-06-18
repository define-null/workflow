#!/bin/bash
# Authenticated Gitea API call for the current repo; prints the raw JSON response.

set -euo pipefail

usage() {
  cat <<'EOF'
Authenticated Gitea API call for the current repo; prints raw JSON (pipe to jq).
<path> is relative to /api/v1/repos/<owner>/<repo>.

Usage: gitea-api <METHOD> <path> [json-body]
  gitea-api GET  /pulls/5/reviews
  gitea-api GET  /pulls/5/reviews/12/comments
  gitea-api POST /issues/5/comments '{"body":"thanks, fixed"}'
Set GITEA_REPO to override the repo name (needed in a git worktree whose
directory name differs from the repo).
EOF
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac

# Load baked credentials if present. Existence-guarded on purpose: a bare `source` of a
# MISSING file is a FATAL error under bash 3.2's set -e (it ignores `|| true`) and aborts
# the script silently. The :?-checks below report clearly if these stay unset.
# shellcheck source=/dev/null
[[ -r "${HOME}/.gitea-workflow" ]] && source "${HOME}/.gitea-workflow"
: "${GITEA_URL:?Set GITEA_URL}"
: "${GITEA_USER:?Set GITEA_USER}"
: "${GITEA_TOKEN:?Set GITEA_TOKEN}"
GITEA_OWNER="${GITEA_OWNER:-$GITEA_USER}"

# Shared helpers (gitea_repo_name). Baked lib path first; fall back to a copy beside this
# script when running from the repo checkout.
LIB="${GITEA_WORKFLOW_LIB:-/usr/local/lib/gitea-workflow/gitea-common.sh}"
[[ -r "$LIB" ]] || LIB="$(dirname "$0")/gitea-common.sh"
# shellcheck source=/dev/null
source "$LIB"

METHOD="${1:-}"; APIPATH="${2:-}"; BODY="${3:-}"
[[ -n "$METHOD" && -n "$APIPATH" ]] || { usage >&2; exit 1; }
# Path is appended to .../repos/<owner>/<repo>; without a leading '/' the URL silently
# mangles (e.g. ".../repopulls/5"). Catch that early rather than emit a confusing 404.
[[ "$APIPATH" == /* ]] || { echo "path must start with '/' (relative to /repos/<owner>/<repo>), got '$APIPATH'." >&2; exit 1; }

git rev-parse --show-toplevel >/dev/null 2>&1 || { echo "Not a git repository." >&2; exit 1; }
REPO="$(gitea_repo_name)"
URL="$GITEA_URL/api/v1/repos/$GITEA_OWNER/$REPO$APIPATH"

if [[ -n "$BODY" ]]; then
  curl --silent --show-error --max-time 30 -X "$METHOD" \
    -H "Authorization: token $GITEA_TOKEN" -H "Content-Type: application/json" \
    --data-binary "$BODY" "$URL"
else
  curl --silent --show-error --max-time 30 -X "$METHOD" \
    -H "Authorization: token $GITEA_TOKEN" "$URL"
fi
