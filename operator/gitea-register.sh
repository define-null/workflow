#!/bin/bash
# Create a repo in Gitea, add a 'gitea' remote, and push it.

set -euo pipefail
SELF="$(basename "$0")"   # named here so the ERR trap needn't run a command (which resets $?)
trap 'echo "$SELF: unexpected failure at line $LINENO (exit $?)" >&2' ERR

usage() {
  cat <<'EOF'
Create a repo in Gitea, add a 'gitea' remote, and push it.

Usage: gitea-register.sh [repo-path]   (default: current directory)
  Prompts to push the current branch or the whole repo (LFS upload skipped).
  GITEA_PUSH_SCOPE=branch|all   skip the prompt
EOF
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
GITEA_CFG="${GITEA_CONFIG:-$SCRIPT_DIR/../.gitea-workflow}"
# Existence-guard before sourcing: a `source` of a MISSING file is a fatal, message-
# swallowing error under bash 3.2's set -e (the `|| {...}` never runs), so check first.
[[ -r "$GITEA_CFG" ]] || {
  echo "Run gitea-setup.sh first, or set GITEA_URL, GITEA_USER, GITEA_TOKEN in the environment." >&2
  exit 1
}
# shellcheck source=/dev/null
source "$GITEA_CFG"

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

# Give each agent user write access so it can push branches and open PRs as itself.
for agent_user in "${GITEA_AGENT_USER:-}" "${GITEA_CODEX_USER:-}"; do
  [[ -n "$agent_user" ]] || continue
  COLLAB=$(curl --silent --show-error --max-time 30 -o /dev/null -w "%{http_code}" \
    -X PUT "$GITEA_URL/api/v1/repos/$GITEA_USER/$REPO_NAME/collaborators/$agent_user" \
    -H "Authorization: token $GITEA_TOKEN" -H "Content-Type: application/json" \
    -d '{"permission":"write"}') || { echo "Could not reach Gitea at $GITEA_URL." >&2; exit 1; }
  case "$COLLAB" in
    204) echo "  Agent '$agent_user' granted write access." ;;
    *)   echo "  Warning: could not add '$agent_user' as collaborator (HTTP $COLLAB)." >&2 ;;
  esac
done

GITEA_REMOTE_URL="$GITEA_URL/$GITEA_USER/$REPO_NAME.git"
if EXISTING_REMOTE=$(git remote get-url gitea 2>/dev/null); then
  if [[ "$EXISTING_REMOTE" == "$GITEA_REMOTE_URL" ]]; then
    echo "  Remote 'gitea' already set: $EXISTING_REMOTE"
  else
    # A stale remote (e.g. a different owner) would push to the wrong place and fail auth;
    # repoint it at the URL this script just created/confirmed.
    git remote set-url gitea "$GITEA_REMOTE_URL"
    echo "  Remote 'gitea' repointed: $EXISTING_REMOTE -> $GITEA_REMOTE_URL"
  fi
else
  git remote add gitea "$GITEA_REMOTE_URL"
  echo "  Added remote: gitea -> $GITEA_REMOTE_URL"
fi

# Choose what to push. --no-verify bypasses the git-lfs pre-push hook either way, so the
# review repo isn't blocked on (possibly missing) LFS objects.
BRANCH="$(git rev-parse --abbrev-ref HEAD)"
SCOPE="${GITEA_PUSH_SCOPE:-}"   # branch | all; prompt if unset and interactive
if [[ -z "$SCOPE" ]]; then
  if [[ -t 0 ]]; then
    echo "Push to Gitea:  1) current branch '$BRANCH' [default]   2) whole repo (all branches + tags)"
    printf "Choice [1/2]: "
    reply=""; read -r reply || true
    case "$reply" in 2) SCOPE=all ;; *) SCOPE=branch ;; esac
  else
    SCOPE=branch
  fi
fi

# Authenticate the push with the host token in a header (same as the agent scripts) so it
# never falls back to an interactive git credential prompt. GITEA_TOKEN is set (it just
# created the repo above); the array always has 2 elements, so it's safe under `set -u`.
GIT_AUTH=(-c "http.extraHeader=Authorization: token $GITEA_TOKEN")

if [[ "$SCOPE" == all ]]; then
  echo "Pushing all branches + tags (LFS upload skipped)..."
  git "${GIT_AUTH[@]}" push --no-verify gitea --all
  git "${GIT_AUTH[@]}" push --no-verify gitea --tags
  echo "Done. Agents can open PRs against any pushed branch."
else
  echo "Pushing branch '$BRANCH' (LFS upload skipped)..."
  git "${GIT_AUTH[@]}" push --no-verify gitea "HEAD:$BRANCH"
  echo "Done. Agents can open PRs against '$BRANCH'."
fi

# Install the squash merge-message template on the base branch so PR merges produce a
# clean commit (PR title + description, no "Reviewed-on:"/"Reviewed-by:" trailers). Gitea
# reads this from the PR's base branch at merge time; a custom template fully replaces the
# built-in message. Written via the contents API (a Gitea-side commit) so the local working
# tree stays untouched — it reaches local/origin only when you next run gitea-sync.sh.
TEMPLATE_SRC="$SCRIPT_DIR/gitea-templates/SQUASH_TEMPLATE.md"
TEMPLATE_DST=".gitea/default_merge_message/SQUASH_TEMPLATE.md"
if [[ -f "$TEMPLATE_SRC" ]]; then
  EXISTS=$(curl --silent --show-error --max-time 30 -o /dev/null -w "%{http_code}" \
    "$GITEA_URL/api/v1/repos/$GITEA_USER/$REPO_NAME/contents/$TEMPLATE_DST?ref=$BRANCH" \
    -H "Authorization: token $GITEA_TOKEN") || { echo "Could not reach Gitea at $GITEA_URL." >&2; exit 1; }
  if [[ "$EXISTS" == 200 ]]; then
    echo "  Merge template already present on '$BRANCH'."
  else
    CONTENT_B64=$(base64 < "$TEMPLATE_SRC" | tr -d '\n')
    PUT=$(curl --silent --show-error --max-time 30 -o /dev/null -w "%{http_code}" \
      -X PUT "$GITEA_URL/api/v1/repos/$GITEA_USER/$REPO_NAME/contents/$TEMPLATE_DST" \
      -H "Authorization: token $GITEA_TOKEN" -H "Content-Type: application/json" \
      -d "{\"branch\":\"$BRANCH\",\"message\":\"chore: add Gitea squash merge template\",\"content\":\"$CONTENT_B64\"}") \
      || { echo "Could not reach Gitea at $GITEA_URL." >&2; exit 1; }
    case "$PUT" in
      201) echo "  Installed squash merge template on '$BRANCH' (merge commit: PR title + description, no Reviewed-on)." ;;
      *)   echo "  Warning: could not install merge template (HTTP $PUT)." >&2 ;;
    esac
  fi
fi
