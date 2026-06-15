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
EOF
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac

source "${HOME}/.gitea-workflow" 2>/dev/null || true
: "${GITEA_URL:?Set GITEA_URL}"
: "${GITEA_USER:?Set GITEA_USER}"
: "${GITEA_TOKEN:?Set GITEA_TOKEN}"
GITEA_OWNER="${GITEA_OWNER:-$GITEA_USER}"

METHOD="${1:-}"; APIPATH="${2:-}"; BODY="${3:-}"
[[ -n "$METHOD" && -n "$APIPATH" ]] || { usage >&2; exit 1; }

TOPLEVEL=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "Not a git repository." >&2; exit 1; }
REPO="$(basename "$TOPLEVEL")"
URL="$GITEA_URL/api/v1/repos/$GITEA_OWNER/$REPO$APIPATH"

if [[ -n "$BODY" ]]; then
  curl --silent --show-error --max-time 30 -X "$METHOD" \
    -H "Authorization: token $GITEA_TOKEN" -H "Content-Type: application/json" \
    --data-binary "$BODY" "$URL"
else
  curl --silent --show-error --max-time 30 -X "$METHOD" \
    -H "Authorization: token $GITEA_TOKEN" "$URL"
fi
