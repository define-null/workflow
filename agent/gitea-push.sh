#!/bin/bash
# Push the current branch to Gitea to update an open PR (auth in header).

set -euo pipefail

usage() {
  cat <<'EOF'
Push the current branch to Gitea to update an open PR (auth in header).

Usage: gitea-push [repo-path]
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
: "${GITEA_URL:?Set GITEA_URL (run inside a template-built sandbox)}"
: "${GITEA_USER:?Set GITEA_USER}"
: "${GITEA_TOKEN:?Set GITEA_TOKEN}"
GITEA_OWNER="${GITEA_OWNER:-$GITEA_USER}"

# Shared helpers (gitea_repo_name). Baked lib path first; fall back to a copy beside this
# script when running from the repo checkout.
LIB="${GITEA_WORKFLOW_LIB:-/usr/local/lib/gitea-workflow/gitea-common.sh}"
[[ -r "$LIB" ]] || LIB="$(dirname "$0")/gitea-common.sh"
# shellcheck source=/dev/null
source "$LIB"

REPO_PATH="${1:-$PWD}"
cd "$REPO_PATH" || { echo "No such repo path: $REPO_PATH" >&2; exit 1; }
git rev-parse --show-toplevel >/dev/null 2>&1 || { echo "$REPO_PATH is not a git repository." >&2; exit 1; }
REPO="$(gitea_repo_name)"
BRANCH="$(git rev-parse --abbrev-ref HEAD)"

echo "Pushing $BRANCH to gitea..."
# --no-verify skips the git-lfs pre-push hook (this review repo doesn't host LFS blobs).
git -c http.extraHeader="Authorization: token $GITEA_TOKEN" push --no-verify "$GITEA_URL/$GITEA_OWNER/$REPO.git" "HEAD:$BRANCH"
echo "Pushed. The open PR for $BRANCH (if any) now reflects the latest commits."
