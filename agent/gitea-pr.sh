#!/bin/bash
# Push the current branch to Gitea and open a pull request.

set -euo pipefail

usage() {
  cat <<'EOF'
Push the current branch to Gitea and open a pull request.

Usage: gitea-pr <base-branch> <title> [body] [repo-path]
  base-branch  branch to merge into (must already exist in Gitea)
  repo-path    default: current dir
Credentials come from ~/.gitea-workflow (or GITEA_URL/USER/TOKEN in the env).
EOF
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac

source "${HOME}/.gitea-workflow" 2>/dev/null || true
: "${GITEA_URL:?Set GITEA_URL (env var, or run gitea-setup.sh)}"
: "${GITEA_USER:?Set GITEA_USER (env var, or run gitea-setup.sh)}"
: "${GITEA_TOKEN:?Set GITEA_TOKEN (env var, or run gitea-setup.sh)}"

if [[ -z "${1:-}" || -z "${2:-}" ]]; then
  usage >&2
  exit 1
fi

BASE="$1"
TITLE="$2"
BODY="${3:-}"
REPO_PATH="${4:-$PWD}"

cd "$REPO_PATH" || { echo "No such repo path: $REPO_PATH" >&2; exit 1; }
TOPLEVEL=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "$REPO_PATH is not a git repository." >&2; exit 1; }
REPO_NAME="$(basename "$TOPLEVEL")"
HEAD_BRANCH="$(git rev-parse --abbrev-ref HEAD)"

if [[ "$HEAD_BRANCH" == "$BASE" ]]; then
  echo "Current branch ($HEAD_BRANCH) is the same as the base ($BASE);" >&2
  echo "check out or create a feature branch before opening a PR." >&2
  exit 1
fi

# Build the request JSON safely (handles quotes/newlines); prefer jq, fall back to python3.
json_payload() {
  if command -v jq >/dev/null 2>&1; then
    HEAD_BRANCH="$HEAD_BRANCH" BASE="$BASE" TITLE="$TITLE" BODY="$BODY" \
      jq -n '{head:env.HEAD_BRANCH, base:env.BASE, title:env.TITLE, body:env.BODY}'
  elif command -v python3 >/dev/null 2>&1; then
    HEAD_BRANCH="$HEAD_BRANCH" BASE="$BASE" TITLE="$TITLE" BODY="$BODY" \
      python3 -c 'import json,os; print(json.dumps({k:os.environ[k.upper()] for k in ("head","base","title","body")}))'
  else
    echo "Need jq or python3 to build the request payload." >&2
    return 1
  fi
}
PAYLOAD=$(json_payload) || exit 1

# Auth goes in a header (not the URL): keeps the token out of .git/config and works
# with the token baked into the sandbox.
REMOTE_URL="$GITEA_URL/$GITEA_USER/$REPO_NAME.git"
echo "Pushing $HEAD_BRANCH to gitea..."
# --no-verify skips the git-lfs pre-push hook (this review repo doesn't host LFS blobs).
git -c http.extraHeader="Authorization: token $GITEA_TOKEN" push --no-verify "$REMOTE_URL" "HEAD:$HEAD_BRANCH"

echo "Opening PR: $HEAD_BRANCH -> $BASE ..."
if ! RESPONSE=$(curl --silent --show-error --max-time 30 -w "\n%{http_code}" \
    -X POST "$GITEA_URL/api/v1/repos/$GITEA_USER/$REPO_NAME/pulls" \
    -H "Authorization: token $GITEA_TOKEN" \
    -H "Content-Type: application/json" \
    --data-binary "$PAYLOAD"); then
  echo "Push succeeded, but could not reach Gitea at $GITEA_URL to create the PR." >&2
  exit 1
fi

HTTP_STATUS=$(printf '%s' "$RESPONSE" | tail -1)
BODY_RESP=$(printf '%s' "$RESPONSE" | sed '$d')

case "$HTTP_STATUS" in
  201)
    PR_URL=$(printf '%s' "$BODY_RESP" | grep -o '"html_url":"[^"]*"' | head -1 | cut -d'"' -f4) || true
    echo "PR created: ${PR_URL:-(see Gitea)}"
    ;;
  409)
    echo "A pull request for $HEAD_BRANCH -> $BASE already exists."
    ;;
  404)
    echo "Push succeeded, but PR creation returned 404 — base branch '$BASE' likely does" >&2
    echo "not exist in Gitea (a PR needs both head and base server-side)." >&2
    echo "$BODY_RESP" >&2
    exit 1
    ;;
  422)
    echo "PR rejected (HTTP 422): no commits between '$HEAD_BRANCH' and '$BASE', or invalid." >&2
    echo "$BODY_RESP" >&2
    exit 1
    ;;
  *)
    echo "Failed to create PR (HTTP $HTTP_STATUS)" >&2
    echo "$BODY_RESP" >&2
    exit 1
    ;;
esac
