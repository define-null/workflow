#!/bin/bash
# Poll a PR until a new comment or review appears since the watch started, then exit.

set -euo pipefail

usage() {
  cat <<'EOF'
Poll a PR until a new comment or review appears since the watch started, then exit so you
can re-read it with gitea-api. Run it in the BACKGROUND (run_in_background) — foreground
blocks your main thread.

Usage: gitea-pr-watch [pr-number] [interval-seconds] [timeout-seconds]
  defaults: open PR for the current branch, interval 30, timeout 3600
Exits 0 on new activity AND on idle timeout (re-run to keep watching) — an idle
timeout is not a failure. Real errors (no PR, bad args, missing jq) exit 1.
EOF
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac

command -v jq >/dev/null 2>&1 || { echo "gitea-pr-watch needs jq." >&2; exit 1; }

PR="${1:-}"; INTERVAL="${2:-30}"; TIMEOUT="${3:-3600}"
if [[ -z "$PR" ]]; then
  BRANCH="$(git rev-parse --abbrev-ref HEAD)"
  PR="$(gitea-api GET "/pulls?state=open&limit=50" | jq -r --arg b "$BRANCH" 'map(select(.head.ref==$b)) | .[0].number // empty')"
  [[ -n "$PR" ]] || { echo "No open PR for the current branch. Pass a PR number." >&2; exit 1; }
fi

# Reject non-numeric timing args up front — a bad value would break the sleep/elapsed loop.
[[ "$INTERVAL" =~ ^[1-9][0-9]*$ ]] || { echo "interval must be a positive integer (got '$INTERVAL')." >&2; exit 1; }
[[ "$TIMEOUT"  =~ ^[1-9][0-9]*$ ]] || { echo "timeout must be a positive integer (got '$TIMEOUT')." >&2; exit 1; }

# Signature = highest issue-comment id + highest review id; grows when either appears.
# Returns non-zero (rather than aborting under set -e) if Gitea is briefly unreachable, so a
# transient blip pauses the watch instead of killing the whole poller.
snapshot() {
  local ic rv
  ic=$(gitea-api GET "/issues/$PR/comments" 2>/dev/null \
        | jq 'if type=="array" then ([.[].id]|max // 0) else 0 end' 2>/dev/null) || return 1
  rv=$(gitea-api GET "/pulls/$PR/reviews" 2>/dev/null \
        | jq 'if type=="array" then ([.[].id]|max // 0) else 0 end' 2>/dev/null) || return 1
  [[ -n "$ic" && -n "$rv" ]] || return 1
  printf '%s %s' "$ic" "$rv"
}

# Establish a baseline, retrying so a slow/restarting Gitea doesn't abort the watch outright.
base=""; tries=0
until base=$(snapshot); do
  tries=$(( tries + 1 ))
  (( tries >= 3 )) && { echo "Could not reach Gitea to baseline PR #$PR after $tries tries." >&2; exit 1; }
  sleep "$INTERVAL"
done

echo "Watching PR #$PR for new comments (every ${INTERVAL}s, up to ${TIMEOUT}s)..."
elapsed=0
while (( elapsed < TIMEOUT )); do
  sleep "$INTERVAL"; elapsed=$(( elapsed + INTERVAL ))
  cur=$(snapshot) || continue    # transient error: skip this tick, keep watching
  if [[ "$cur" != "$base" ]]; then
    echo "New activity on PR #$PR — read it with: gitea-api GET /issues/$PR/comments  and  gitea-api GET /pulls/$PR/reviews"
    exit 0
  fi
done
echo "No new activity on PR #$PR after ${TIMEOUT}s — re-run gitea-pr-watch to keep watching."
exit 0
