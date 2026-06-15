#!/bin/bash
# Poll a PR until a new comment or review appears since the watch started, then exit.

set -euo pipefail

usage() {
  cat <<'EOF'
Poll a PR until a new comment or review appears since the watch started, then exit so you
can re-read it with gitea-api. Run it in the BACKGROUND (run_in_background) — foreground
blocks your main thread.

Usage: gitea-pr-watch [pr-number] [interval-seconds] [timeout-seconds]
  defaults: open PR for the current branch, interval 30, timeout 1800
EOF
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac

command -v jq >/dev/null 2>&1 || { echo "gitea-pr-watch needs jq." >&2; exit 1; }

PR="${1:-}"; INTERVAL="${2:-30}"; TIMEOUT="${3:-1800}"
if [[ -z "$PR" ]]; then
  BRANCH="$(git rev-parse --abbrev-ref HEAD)"
  PR="$(gitea-api GET "/pulls?state=open&limit=50" | jq -r --arg b "$BRANCH" 'map(select(.head.ref==$b)) | .[0].number // empty')"
  [[ -n "$PR" ]] || { echo "No open PR for the current branch. Pass a PR number." >&2; exit 1; }
fi

# Signature = highest issue-comment id + highest review id; grows when either appears.
snapshot() {
  echo "$(gitea-api GET "/issues/$PR/comments" | jq 'if type=="array" then ([.[].id]|max // 0) else 0 end') \
$(gitea-api GET "/pulls/$PR/reviews" | jq 'if type=="array" then ([.[].id]|max // 0) else 0 end')"
}

base=$(snapshot)
echo "Watching PR #$PR for new comments (every ${INTERVAL}s, up to ${TIMEOUT}s)..."
elapsed=0
while (( elapsed < TIMEOUT )); do
  sleep "$INTERVAL"; elapsed=$(( elapsed + INTERVAL ))
  if [[ "$(snapshot)" != "$base" ]]; then
    echo "New activity on PR #$PR — read it with: gitea-api GET /issues/$PR/comments  and  gitea-api GET /pulls/$PR/reviews"
    exit 0
  fi
done
echo "No new comments after ${TIMEOUT}s." >&2
exit 1
