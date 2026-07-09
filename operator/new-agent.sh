#!/bin/bash
# Create a NEW sandbox from the Gitea-workflow template for a repo, then attach to it.

set -euo pipefail
SELF="$(basename "$0")"   # named here so the ERR trap needn't run a command (which resets $?)
trap 'echo "$SELF: unexpected failure at line $LINENO (exit $?)" >&2' ERR

usage() {
  cat <<'EOF'
Create a sandbox from the template for a repo and attach (run from inside the repo).
Each run makes a distinctly-named sandbox, so several agents can work one repo at once.

Usage: new-agent.sh [--claude|--codex|--kind KIND] [--tag TAG] [name] [repo-path]
  --claude / --codex     which agent to spawn (default claude); picks the matching template
  --tag TAG              image tag to run (default gitea-workflow-<kind>:v1)
  name                   sandbox name (default <repo>-<pid>)
  repo-path              default: current dir
  A lone path-like argument is taken as the repo, so `new-agent.sh ~/path/to/repo`
  works without naming the sandbox. Give both to set the name too: `name repo-path`.
  GITEA_AGENT_KIND       same as --claude/--codex (default claude)
  GITEA_TEMPLATE_AGENT   override the sbx image agent (default: the kind)
  GITEA_TEMPLATE_TAG     override the image tag (--tag wins; default gitea-workflow-<kind>:v1)
  GITEA_SBX_CLONE=0      disable --clone (bind-mount the repo instead of a read-only clone)
EOF
}

KIND="${GITEA_AGENT_KIND:-claude}"
TAG_OVERRIDE=""
# Optional leading options, so the positional [name] [repo] args are unchanged.
while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --claude)  KIND=claude; shift ;;
    --codex)   KIND=codex;  shift ;;
    --kind)    KIND="${2:?--kind needs a value (claude|codex)}"; shift 2 ;;
    --tag)     TAG_OVERRIDE="${2:?--tag needs a value}"; shift 2 ;;
    --)        shift; break ;;
    -*)        echo "Unknown option '$1'." >&2; usage >&2; exit 1 ;;
    *)         break ;;
  esac
done
case "$KIND" in claude|codex) ;; *) echo "Unknown kind '$KIND' (want claude|codex)." >&2; exit 1 ;; esac

NAME="${1:-}"
REPO_PATH="${2:-$PWD}"
# Convenience: a lone path-like argument is the repo, not the sandbox name — so
# `new-agent.sh ~/path/to/repo` works without inventing a name (auto-named below).
if [[ $# -eq 1 && ( "$NAME" == */* || -d "$NAME" ) ]]; then
  REPO_PATH="$NAME"
  NAME=""
fi
AGENT="${GITEA_TEMPLATE_AGENT:-$KIND}"
# --tag wins over GITEA_TEMPLATE_TAG, which wins over the default.
TAG="${TAG_OVERRIDE:-${GITEA_TEMPLATE_TAG:-gitea-workflow-$KIND:v1}}"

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
