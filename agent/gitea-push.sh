#!/bin/bash
# Push the current branch to Gitea to update an open PR (auth in header).

set -euo pipefail

usage() {
  cat <<'EOF'
Push the current branch to Gitea to update an open PR (auth in header).

Usage: gitea-push [repo-path]
EOF
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac

source "${HOME}/.gitea-workflow" 2>/dev/null || true
: "${GITEA_URL:?Set GITEA_URL (run inside a template-built sandbox)}"
: "${GITEA_USER:?Set GITEA_USER}"
: "${GITEA_TOKEN:?Set GITEA_TOKEN}"
GITEA_OWNER="${GITEA_OWNER:-$GITEA_USER}"

REPO_PATH="${1:-$PWD}"
cd "$REPO_PATH" || { echo "No such repo path: $REPO_PATH" >&2; exit 1; }
TOPLEVEL=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "$REPO_PATH is not a git repository." >&2; exit 1; }
REPO="$(basename "$TOPLEVEL")"
BRANCH="$(git rev-parse --abbrev-ref HEAD)"

echo "Pushing $BRANCH to gitea..."
# --no-verify skips the git-lfs pre-push hook (this review repo doesn't host LFS blobs).
git -c http.extraHeader="Authorization: token $GITEA_TOKEN" push --no-verify "$GITEA_URL/$GITEA_OWNER/$REPO.git" "HEAD:$BRANCH"
echo "Pushed. The open PR for $BRANCH (if any) now reflects the latest commits."
