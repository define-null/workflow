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
Set GITEA_REPO to override the repo name (needed when working in a git worktree
whose directory name differs from the repo).
EOF
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac

# Load baked credentials if present. Existence-guarded on purpose: a bare `source` of a
# MISSING file is a FATAL error under bash 3.2's set -e (it ignores `|| true`) and aborts
# the script silently. The :?-checks below report clearly if these stay unset.
# shellcheck source=/dev/null
[[ -r "${HOME}/.gitea-workflow" ]] && source "${HOME}/.gitea-workflow"
: "${GITEA_URL:?Set GITEA_URL (env var, or run gitea-setup.sh)}"
: "${GITEA_USER:?Set GITEA_USER (env var, or run gitea-setup.sh)}"
: "${GITEA_TOKEN:?Set GITEA_TOKEN (env var, or run gitea-setup.sh)}"
GITEA_OWNER="${GITEA_OWNER:-$GITEA_USER}"   # repo namespace (the owner); falls back to the user
command -v jq >/dev/null 2>&1 || { echo "gitea-pr needs jq." >&2; exit 1; }

# Shared helpers (gitea_repo_name). Baked lib path first; fall back to a copy beside this
# script when running from the repo checkout.
LIB="${GITEA_WORKFLOW_LIB:-/usr/local/lib/gitea-workflow/gitea-common.sh}"
[[ -r "$LIB" ]] || LIB="$(dirname "$0")/gitea-common.sh"
# shellcheck source=/dev/null
source "$LIB"

if [[ -z "${1:-}" || -z "${2:-}" ]]; then
  usage >&2
  exit 1
fi

BASE="$1"
TITLE="$2"
BODY="${3:-}"
REPO_PATH="${4:-$PWD}"

cd "$REPO_PATH" || { echo "No such repo path: $REPO_PATH" >&2; exit 1; }
git rev-parse --show-toplevel >/dev/null 2>&1 || { echo "$REPO_PATH is not a git repository." >&2; exit 1; }
REPO_NAME="$(gitea_repo_name)"
HEAD_BRANCH="$(git rev-parse --abbrev-ref HEAD)"

if [[ "$HEAD_BRANCH" == "$BASE" ]]; then
  echo "Current branch ($HEAD_BRANCH) is the same as the base ($BASE);" >&2
  echo "check out or create a feature branch before opening a PR." >&2
  exit 1
fi

# jq builds the request JSON safely (handles quotes/newlines in the title/body).
PAYLOAD=$(HEAD_BRANCH="$HEAD_BRANCH" BASE="$BASE" TITLE="$TITLE" BODY="$BODY" \
  jq -n '{head:env.HEAD_BRANCH, base:env.BASE, title:env.TITLE, body:env.BODY}')

# Auth goes in a header (not the URL): keeps the token out of .git/config and works
# with the token baked into the sandbox.
REMOTE_URL="$GITEA_URL/$GITEA_OWNER/$REPO_NAME.git"
echo "Pushing $HEAD_BRANCH to gitea..."
# --no-verify skips the git-lfs pre-push hook (this review repo doesn't host LFS blobs).
git -c http.extraHeader="Authorization: token $GITEA_TOKEN" push --no-verify "$REMOTE_URL" "HEAD:$HEAD_BRANCH"

echo "Opening PR: $HEAD_BRANCH -> $BASE ..."
if ! RESPONSE=$(curl --silent --show-error --max-time 30 -w "\n%{http_code}" \
    -X POST "$GITEA_URL/api/v1/repos/$GITEA_OWNER/$REPO_NAME/pulls" \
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
    PR_URL=$(printf '%s' "$BODY_RESP" | jq -r '.html_url // empty')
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
