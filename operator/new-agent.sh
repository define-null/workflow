#!/bin/bash
# Create a NEW sandbox from the Gitea-workflow template for a repo, then attach to it.
# Run it from inside your project repo. Each run makes a distinctly-named sandbox, so
# several agents can work one repo at once (`sbx run AGENT <repo>` alone would just
# reattach to a single default-named sandbox).
# Usage: ./operator/new-agent.sh [name] [repo-path]   (repo-path defaults to current dir)
#   Override the image via env: GITEA_TEMPLATE_AGENT (default claude), GITEA_TEMPLATE_TAG.
#   --clone is on by default (agent works on a read-only in-container clone; its commits
#   are reachable on the host via the `sandbox-<name>` remote). Set GITEA_SBX_CLONE=0 to disable.

set -euo pipefail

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
