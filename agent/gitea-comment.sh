#!/bin/bash
# Post a comment on a Gitea PR's conversation thread.

set -euo pipefail

usage() {
  cat <<'EOF'
Post a comment on a Gitea PR's conversation thread.

Usage: gitea-comment <pr-number> <body> [repo-path]
EOF
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac

source "${HOME}/.gitea-workflow" 2>/dev/null || true
: "${GITEA_URL:?Set GITEA_URL}"
: "${GITEA_USER:?Set GITEA_USER}"
: "${GITEA_TOKEN:?Set GITEA_TOKEN}"
GITEA_OWNER="${GITEA_OWNER:-$GITEA_USER}"
command -v jq >/dev/null 2>&1 || { echo "gitea-comment needs jq." >&2; exit 1; }

PR="${1:-}"; BODY="${2:-}"; REPO_PATH="${3:-$PWD}"
[[ -n "$PR" && -n "$BODY" ]] || { usage >&2; exit 1; }
cd "$REPO_PATH" || { echo "No such repo path: $REPO_PATH" >&2; exit 1; }
TOPLEVEL=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "$REPO_PATH is not a git repository." >&2; exit 1; }
REPO="$(basename "$TOPLEVEL")"

PAYLOAD=$(BODY="$BODY" jq -n '{body:env.BODY}')
if ! RESPONSE=$(curl --silent --show-error --max-time 30 -w "\n%{http_code}" \
    -X POST "$GITEA_URL/api/v1/repos/$GITEA_OWNER/$REPO/issues/$PR/comments" \
    -H "Authorization: token $GITEA_TOKEN" -H "Content-Type: application/json" \
    --data-binary "$PAYLOAD"); then
  echo "Could not reach Gitea at $GITEA_URL." >&2; exit 1
fi
HTTP=$(printf '%s' "$RESPONSE" | tail -1)
[[ "$HTTP" == 201 ]] || { echo "Failed to post comment (HTTP $HTTP): $(printf '%s' "$RESPONSE" | sed '$d')" >&2; exit 1; }
echo "Comment posted: $(printf '%s' "$RESPONSE" | sed '$d' | jq -r '.html_url // empty')"
