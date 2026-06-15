#!/bin/bash
# Create a repo in Gitea, add a 'gitea' remote, and push it.
# Usage: ./operator/gitea-register.sh [repo-path]   (default: current directory)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck disable=SC1090
source "${GITEA_CONFIG:-$SCRIPT_DIR/../.gitea-workflow}" 2>/dev/null || {
  echo "Run gitea-setup.sh first, or set GITEA_URL, GITEA_USER, GITEA_TOKEN in the environment." >&2
  exit 1
}

REPO_PATH="${1:-$PWD}"
cd "$REPO_PATH" || { echo "No such repo path: $REPO_PATH" >&2; exit 1; }
TOPLEVEL=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "$REPO_PATH is not a git repository." >&2; exit 1; }
REPO_NAME="$(basename "$TOPLEVEL")"

echo "Registering '$REPO_NAME' in Gitea..."
if ! RESPONSE=$(curl --silent --show-error --max-time 30 -o /dev/null -w "%{http_code}" \
    -X POST "$GITEA_URL/api/v1/user/repos" \
    -H "Authorization: token $GITEA_TOKEN" \
    -H "Content-Type: application/json" \
    -d "{\"name\": \"$REPO_NAME\", \"private\": false, \"auto_init\": false}"); then
  echo "Could not reach Gitea at $GITEA_URL — is it running?" >&2
  exit 1
fi

case "$RESPONSE" in
  201) echo "  Created repo: $GITEA_URL/$GITEA_USER/$REPO_NAME" ;;
  409) echo "  Repo already exists in Gitea." ;;
  *)   echo "  Failed to create repo (HTTP $RESPONSE)" >&2; exit 1 ;;
esac

GITEA_REMOTE_URL="$GITEA_URL/$GITEA_USER/$REPO_NAME.git"
if git remote get-url gitea >/dev/null 2>&1; then
  echo "  Remote 'gitea' already set: $(git remote get-url gitea)"
else
  git remote add gitea "$GITEA_REMOTE_URL"
  echo "  Added remote: gitea -> $GITEA_REMOTE_URL"
fi

git push gitea --all
git push gitea --tags
echo "Done."
