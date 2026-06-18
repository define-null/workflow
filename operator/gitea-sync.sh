#!/bin/bash
# After merging a PR in Gitea, fast-forward the branch and push to GitHub (origin).

set -euo pipefail
SELF="$(basename "$0")"   # named here so the ERR trap needn't run a command (which resets $?)
trap 'echo "$SELF: unexpected failure at line $LINENO (exit $?)" >&2' ERR

usage() {
  cat <<'EOF'
After merging a PR in Gitea, fast-forward the branch and push to GitHub (origin).

Usage: gitea-sync.sh [branch] [repo-path]   (defaults: main, current dir)
EOF
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac

# Load the host token so the fetch from Gitea authenticates via a header (no credential prompt).
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
GITEA_CFG="${GITEA_CONFIG:-$SCRIPT_DIR/../.gitea-workflow}"
# shellcheck source=/dev/null
[[ -r "$GITEA_CFG" ]] && source "$GITEA_CFG"

BRANCH="${1:-main}"
REPO_PATH="${2:-$PWD}"

cd "$REPO_PATH" || { echo "No such repo path: $REPO_PATH" >&2; exit 1; }

if ! git remote get-url gitea >/dev/null 2>&1; then
  echo "No 'gitea' remote found. Run gitea-register.sh first." >&2
  exit 1
fi

echo "Fetching from gitea..."
if [[ -n "${GITEA_TOKEN:-}" ]]; then
  git -c "http.extraHeader=Authorization: token $GITEA_TOKEN" fetch gitea
else
  git fetch gitea   # public repo (anonymous read) or git's own credential helper
fi

echo "Syncing $BRANCH..."
git checkout "$BRANCH"
git merge "gitea/$BRANCH" --ff-only || {
  echo "Fast-forward failed — gitea/$BRANCH has diverged from local $BRANCH." >&2
  echo "Inspect with: git log HEAD..gitea/$BRANCH --oneline" >&2
  exit 1
}

echo "Pushing to origin..."
git push origin "$BRANCH"
echo "Done: gitea/$BRANCH -> origin/$BRANCH"
