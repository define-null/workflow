#!/bin/bash
# Fetch a Gitea PR's review feedback (general + inline comments) and conflict status.

set -euo pipefail

usage() {
  cat <<'EOF'
Fetch a Gitea PR's review feedback (general + inline comments) and conflict status.

Usage: gitea-pr-comments [pr-number] [repo-path]
  pr-number   default: the open PR for the current branch
EOF
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac

source "${HOME}/.gitea-workflow" 2>/dev/null || true
: "${GITEA_URL:?Set GITEA_URL (run inside a template-built sandbox)}"
: "${GITEA_USER:?Set GITEA_USER}"
: "${GITEA_TOKEN:?Set GITEA_TOKEN}"
GITEA_OWNER="${GITEA_OWNER:-$GITEA_USER}"

command -v jq >/dev/null 2>&1 || { echo "gitea-pr-comments needs jq." >&2; exit 1; }

PR="${1:-}"
REPO_PATH="${2:-$PWD}"
cd "$REPO_PATH" || { echo "No such repo path: $REPO_PATH" >&2; exit 1; }
TOPLEVEL=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "$REPO_PATH is not a git repository." >&2; exit 1; }
REPO="$(basename "$TOPLEVEL")"

api() {
  curl --silent --show-error --max-time 30 \
    -H "Authorization: token $GITEA_TOKEN" "$GITEA_URL/api/v1/repos/$GITEA_OWNER/$REPO$1"
}

if [[ -z "$PR" ]]; then
  BRANCH="$(git rev-parse --abbrev-ref HEAD)"
  PR="$(api "/pulls?state=open&limit=50" | jq -r --arg b "$BRANCH" 'map(select(.head.ref==$b)) | .[0].number // empty')"
  [[ -n "$PR" ]] || { echo "No open PR found for branch '$BRANCH'. Pass a PR number explicitly." >&2; exit 1; }
fi

PR_JSON="$(api "/pulls/$PR")"
echo "=== PR #$PR: $(printf '%s' "$PR_JSON" | jq -r '.title') ==="
echo "state: $(printf '%s' "$PR_JSON" | jq -r '.state')  url: $(printf '%s' "$PR_JSON" | jq -r '.html_url')"

base_ref="$(printf '%s' "$PR_JSON" | jq -r '.base.ref')"
case "$(printf '%s' "$PR_JSON" | jq -r '.mergeable')" in
  true)  echo "mergeable: yes (no conflicts with base '$base_ref')" ;;
  false) echo "mergeable: NO -- conflicts with base '$base_ref'; rebase/merge it in, resolve, then gitea-push." ;;
  *)     echo "mergeable: unknown (Gitea may still be computing it; re-run shortly)" ;;
esac

# jq guards (`if type=="array"`) keep an error object from aborting the rest. Comments
# not authored by GITEA_USER (the agent) are the reviewer's feedback to address.
echo
echo "## General comments"
general="$(api "/issues/$PR/comments" | jq -r 'if type=="array" then .[] | "- [\(.user.login)] \(.body)" else empty end')"
if [[ -n "$general" ]]; then printf '%s\n' "$general"; else echo "(none)"; fi

echo
echo "## Inline code comments"
inline=""
for rid in $(api "/pulls/$PR/reviews" | jq -r 'if type=="array" then .[].id else empty end'); do
  c="$(api "/pulls/$PR/reviews/$rid/comments" \
    | jq -r 'if type=="array" then .[] | "- [\(.user.login)] \(.path):\(.original_line // .line // "?")\n    \(.body)" else empty end')"
  [[ -n "$c" ]] && inline+="$c"$'\n'
done
if [[ -n "$inline" ]]; then printf '%s' "$inline"; else echo "(none)"; fi
