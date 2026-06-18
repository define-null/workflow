#!/bin/bash
# Create a NEW sandbox from the Gitea-workflow template for a repo, then attach to it.

set -Eeuo pipefail
SELF="$(basename "$0")"   # named here so the ERR trap needn't run a command (which resets $?)
trap 'echo "$SELF: unexpected failure at line $LINENO (exit $?)" >&2' ERR

usage() {
  cat <<'EOF'
Create a sandbox from the template for a repo and attach (run from inside the repo).
Each run makes a distinctly-named sandbox, so several agents can work one repo at once.

Usage: new-agent.sh [name] [repo-path]   (repo-path defaults to current dir)
  GITEA_TEMPLATE_AGENT   image agent (default claude)
  GITEA_TEMPLATE_TAG     image tag (default gitea-workflow:v1)
  GITEA_SBX_CLONE=0      disable --clone (bind-mount the repo instead of a read-only clone)
EOF
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac

NAME="${1:-}"
REPO_PATH="${2:-$PWD}"
AGENT="${GITEA_TEMPLATE_AGENT:-claude}"
TAG="${GITEA_TEMPLATE_TAG:-gitea-workflow:v1}"

CLONE_FLAG="--clone"
[[ "${GITEA_SBX_CLONE:-1}" == 0 ]] && CLONE_FLAG=""

cd "$REPO_PATH" || { echo "No such repo path: $REPO_PATH" >&2; exit 1; }
TOPLEVEL=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "$REPO_PATH is not a git repository." >&2; exit 1; }
REPO="$(basename "$TOPLEVEL")"
NAME="${NAME:-$REPO-$$}"

echo "+ sbx create ${CLONE_FLAG:+$CLONE_FLAG }--name $NAME -t $TAG $AGENT $TOPLEVEL"
# shellcheck disable=SC2086
sbx create $CLONE_FLAG --name "$NAME" -t "$TAG" "$AGENT" "$TOPLEVEL"

echo "+ sbx run $NAME"
exec sbx run "$NAME"
