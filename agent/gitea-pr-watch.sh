#!/bin/bash
# Poll a PR until a new comment/review appears (since the watch started), then print it.

set -euo pipefail

usage() {
  cat <<'EOF'
Poll a PR until a new comment or review appears since the watch started, then print it.
Blocks until activity or timeout. NOTE: the agent is not a daemon — this only watches
while it runs (in the foreground), not in the background between your messages.

Usage: gitea-pr-watch [pr-number] [interval-seconds] [timeout-seconds]
  defaults: open PR for the current branch, interval 30, timeout 1800
EOF
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac

source "${HOME}/.gitea-workflow" 2>/dev/null || true
: "${GITEA_URL:?Set GITEA_URL}"
: "${GITEA_USER:?Set GITEA_USER}"
: "${GITEA_TOKEN:?Set GITEA_TOKEN}"
GITEA_OWNER="${GITEA_OWNER:-$GITEA_USER}"
command -v jq >/dev/null 2>&1 || { echo "gitea-pr-watch needs jq." >&2; exit 1; }

PR="${1:-}"; INTERVAL="${2:-30}"; TIMEOUT="${3:-1800}"
TOPLEVEL=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "Not a git repository." >&2; exit 1; }
REPO="$(basename "$TOPLEVEL")"
api() { curl --silent --show-error --max-time 30 -H "Authorization: token $GITEA_TOKEN" "$GITEA_URL/api/v1/repos/$GITEA_OWNER/$REPO$1"; }

if [[ -z "$PR" ]]; then
  BRANCH="$(git rev-parse --abbrev-ref HEAD)"
  PR="$(api "/pulls?state=open&limit=50" | jq -r --arg b "$BRANCH" 'map(select(.head.ref==$b)) | .[0].number // empty')"
  [[ -n "$PR" ]] || { echo "No open PR for the current branch. Pass a PR number." >&2; exit 1; }
fi

# Signature = highest issue-comment id + highest review id; it grows when either appears.
snapshot() {
  echo "$(api "/issues/$PR/comments" | jq 'if type=="array" then ([.[].id]|max // 0) else 0 end') \
$(api "/pulls/$PR/reviews" | jq 'if type=="array" then ([.[].id]|max // 0) else 0 end')"
}

base=$(snapshot)
echo "Watching PR #$PR for new comments (every ${INTERVAL}s, up to ${TIMEOUT}s)..."
elapsed=0
while (( elapsed < TIMEOUT )); do
  sleep "$INTERVAL"; elapsed=$(( elapsed + INTERVAL ))
  if [[ "$(snapshot)" != "$base" ]]; then
    echo "New activity on PR #$PR:"
    gitea-pr-comments "$PR"
    exit 0
  fi
done
echo "No new comments after ${TIMEOUT}s." >&2
exit 1
