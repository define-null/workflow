#!/bin/bash
# Build an sbx template that bakes the Gitea config, agent scripts, and skills.

set -euo pipefail
SELF="$(basename "$0")"   # named here so the ERR trap needn't run a command (which resets $?)
trap 'echo "$SELF: unexpected failure at line $LINENO (exit $?)" >&2' ERR

usage() {
  cat <<'EOF'
Build an sbx template so agents can open PRs against the host Gitea with no setup.

Usage: build-template.sh [AGENT] [TAG]
  AGENT   sbx agent to base the template on (default: claude; use 'codex' for Codex)
  TAG     image tag to save                 (default: gitea-workflow-<kind>:v1)

The build KIND (claude|codex) is derived from AGENT unless WORKFLOW_AGENT_KIND is set.
It selects the agent Gitea identity to bake and the instruction format:
  claude -> ~/.claude/CLAUDE.md + ~/.claude/skills/*  (skill auto-surfaces the commands)
  codex  -> ~/.codex/AGENTS.md  (commands inlined; Codex has no skills)

Both bake ~/.gitea-workflow (token, URL rewritten to host.docker.internal) and agent/*.sh
on PATH, then run bootstrap.sh in the builder for your extra tools.

SECURITY: the token is baked into image layers. Keep the image local (never
`sbx template save --output`), and rebuild after rotating the token.
EOF
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac

AGENT="${1:-claude}"
# KIND drives which identity + instruction set to bake. Derive it from the agent image name
# unless overridden — sbx agent images are named 'claude' / 'codex'.
case "${WORKFLOW_AGENT_KIND:-$AGENT}" in
  *codex*) KIND=codex ;;
  *)       KIND=claude ;;
esac
TAG="${2:-gitea-workflow-$KIND:v1}"
BUILDER="gitea-template-builder"

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HOST_CONFIG="${GITEA_CONFIG:-$REPO_ROOT/.gitea-workflow}"
# The URL agents use from inside a sandbox (NOT localhost, which is the sandbox).
SANDBOX_URL="${GITEA_SANDBOX_URL:-http://host.docker.internal:3000}"

# The workflow-repo commit this image is built from — stamped into the baked gitea-common.sh
# so an agent can query it with `gitea-version`. describe --always --dirty = short sha, with a
# -dirty suffix if the tree has uncommitted changes (so a throwaway build is recognizable).
WF_VERSION="$(git -C "$REPO_ROOT" describe --always --dirty 2>/dev/null || echo unknown)"

[[ -f "$HOST_CONFIG" ]] || { echo "Missing $HOST_CONFIG -- run gitea-setup.sh first." >&2; exit 1; }
# shellcheck disable=SC1090
source "$HOST_CONFIG"
: "${GITEA_USER:?GITEA_USER (repo owner) not set in $HOST_CONFIG}"

# Pick the agent identity for this KIND. bash 3.2 has no ${var^^}, so map explicitly.
case "$KIND" in
  claude) BAKE_USER="${GITEA_AGENT_USER:-}"; BAKE_TOKEN="${GITEA_AGENT_TOKEN:-}" ;;
  codex)  BAKE_USER="${GITEA_CODEX_USER:-}"; BAKE_TOKEN="${GITEA_CODEX_TOKEN:-}" ;;
esac
: "${BAKE_USER:?no agent user for kind '$KIND' in $HOST_CONFIG — re-run gitea-setup.sh}"
: "${BAKE_TOKEN:?no agent token for kind '$KIND' in $HOST_CONFIG — re-run gitea-setup.sh}"

echo "Building template '$TAG' (kind '$KIND', identity '$BAKE_USER') from agent '$AGENT' (workflow commit $WF_VERSION)..."

# Fresh builder sandbox (drop any stale one first so --name is free).
sbx rm -f "$BUILDER" >/dev/null 2>&1 || true
sbx create --name "$BUILDER" "$AGENT" "$REPO_ROOT" >/dev/null

# Discover the sandbox's agent user/group/home (varies by image). sbx cp preserves
# the HOST uid, so copied files land owned by an unmapped uid and must be re-owned.
AGENT_USER="$(sbx exec "$BUILDER" sh -c 'id -un')"
AGENT_GROUP="$(sbx exec "$BUILDER" sh -c 'id -gn')"
AGENT_HOME="$(sbx exec "$BUILDER" sh -c 'printf %s "$HOME"')"

# Generate the baked config: token included, URL rewritten for sandbox reachability.
# Scratch file is kept inside the repo (.tmp/ is gitignored), never in /tmp.
TMP_DIR="$REPO_ROOT/.tmp"
mkdir -p "$TMP_DIR"
TMP_CONFIG="$(mktemp "$TMP_DIR/gitea-config.XXXXXX")"
trap 'rm -f "$TMP_CONFIG"' EXIT
# Bake the AGENT identity: GITEA_OWNER is the repo namespace (you); GITEA_USER/TOKEN are
# the per-kind agent (claude or codex). The host token is never baked.
cat > "$TMP_CONFIG" <<EOF
export GITEA_URL="$SANDBOX_URL"
export GITEA_OWNER="$GITEA_USER"
export GITEA_USER="$BAKE_USER"
export GITEA_TOKEN="$BAKE_TOKEN"
EOF

# Place config in the agent's home, owned by the agent user, mode 0600. Done as
# root because the copied file retains the host uid until re-owned.
sbx cp "$TMP_CONFIG" "$BUILDER:/tmp/.gitea-workflow"
sbx exec -u root -e "U=$AGENT_USER" -e "G=$AGENT_GROUP" -e "H=$AGENT_HOME" "$BUILDER" sh -c '
  set -e
  install -m 600 -o "$U" -g "$G" /tmp/.gitea-workflow "$H/.gitea-workflow"
  rm -f /tmp/.gitea-workflow
'

# Install the agent helper scripts on PATH (needs root for /usr/local/bin). The shared
# library (gitea-common.sh) is sourced by the others, not run — it goes in a lib dir,
# keeping its .sh name, so it never becomes a PATH command.
sbx cp "$REPO_ROOT/agent" "$BUILDER:/tmp/agent-scripts"
sbx exec -u root -e "WF_VERSION=$WF_VERSION" "$BUILDER" sh -c '
  set -e
  mkdir -p /usr/local/lib/gitea-workflow
  for f in /tmp/agent-scripts/*.sh; do
    [ -e "$f" ] || continue
    base="$(basename "$f" .sh)"
    if [ "$base" = gitea-common ]; then
      install -m 0644 "$f" "/usr/local/lib/gitea-workflow/gitea-common.sh"
    else
      install -m 0755 "$f" "/usr/local/bin/$base"
    fi
  done
  # Stamp the build version into the installed shared lib, so every sourced command and
  # `gitea-version` report the workflow-repo commit this image was built from.
  sed -i "s|^GITEA_WORKFLOW_VERSION=.*|GITEA_WORKFLOW_VERSION=\"$WF_VERSION\"|" /usr/local/lib/gitea-workflow/gitea-common.sh
  rm -rf /tmp/agent-scripts
'

# Bake the per-kind agent instructions so every session knows the PR workflow.
if [[ "$KIND" == claude ]]; then
  # Claude: skills (auto-surfaced by description) + a user-level CLAUDE.md (always in context).
  # Each skills/<name>/ lands at ~/.claude/skills/<name>/, owned by the agent user.
  sbx cp "$REPO_ROOT/skills" "$BUILDER:/tmp/skills"
  sbx exec -u root -e "U=$AGENT_USER" -e "G=$AGENT_GROUP" -e "H=$AGENT_HOME" "$BUILDER" sh -c '
    set -e
    mkdir -p "$H/.claude/skills"
    for d in /tmp/skills/*/; do
      [ -d "$d" ] || continue
      name="$(basename "$d")"
      rm -rf "$H/.claude/skills/$name"
      cp -r "$d" "$H/.claude/skills/$name"
    done
    chown -R "$U:$G" "$H/.claude/skills"
    rm -rf /tmp/skills
  '
  sbx cp "$REPO_ROOT/claude/CLAUDE.md" "$BUILDER:/tmp/CLAUDE.md"
  sbx exec -u root -e "U=$AGENT_USER" -e "G=$AGENT_GROUP" -e "H=$AGENT_HOME" "$BUILDER" sh -c '
    set -e
    mkdir -p "$H/.claude"
    install -m 644 -o "$U" -g "$G" /tmp/CLAUDE.md "$H/.claude/CLAUDE.md"
    rm -f /tmp/CLAUDE.md
  '
else
  # Codex: no skills concept — the PR commands are inlined in a global ~/.codex/AGENTS.md,
  # which Codex reads on the first turn of every session.
  sbx cp "$REPO_ROOT/codex/AGENTS.md" "$BUILDER:/tmp/AGENTS.md"
  sbx exec -u root -e "U=$AGENT_USER" -e "G=$AGENT_GROUP" -e "H=$AGENT_HOME" "$BUILDER" sh -c '
    set -e
    mkdir -p "$H/.codex"
    install -m 644 -o "$U" -g "$G" /tmp/AGENTS.md "$H/.codex/AGENTS.md"
    rm -f /tmp/AGENTS.md
  '
fi

# Optional: run the repo's bootstrap.sh inside the builder (as the agent user) to bake in
# extra tools / Claude plugins / skills. It needs egress to its install sources — allow
# those domains in sbx policy first. Skipped if bootstrap.sh is absent.
if [[ -f "$REPO_ROOT/bootstrap.sh" ]]; then
  echo "Running bootstrap.sh in the builder..."
  sbx cp "$REPO_ROOT/bootstrap.sh" "$BUILDER:/tmp/bootstrap.sh"
  # WORKFLOW_AGENT_KIND tells bootstrap.sh whether to run the Claude-only installs.
  sbx exec -e "WORKFLOW_AGENT_KIND=$KIND" "$BUILDER" bash /tmp/bootstrap.sh   # as the agent user; `bash` needs no chmod
  sbx exec -u root "$BUILDER" rm -f /tmp/bootstrap.sh   # root: /tmp is sticky + host-owned
fi

# The gitea-* agent commands need jq; warn if the image lacks it.
if ! sbx exec "$BUILDER" sh -c 'command -v jq >/dev/null 2>&1'; then
  echo "WARNING: jq not found in the image; the gitea-* agent commands need it." >&2
fi

# Snapshot to a reusable template image. The sandbox must be stopped first.
sbx stop "$BUILDER" >/dev/null 2>&1 || true
sbx template save "$BUILDER" "$TAG"
sbx rm -f "$BUILDER" >/dev/null 2>&1 || true

cat <<EOF

Template saved: $TAG  (kind '$KIND', workflow commit $WF_VERSION — agents can check with: gitea-version)
Next:
  make allow_sbx_access_gitea            # once per host: egress rule (still required)
  cd <your-repo> && $REPO_ROOT/operator/new-agent.sh --$KIND   # create a sandbox + attach

  (new-agent.sh runs from inside your repo and makes a uniquely-named sandbox each
   time, so you can run several agents on one repo. It prints the 'sbx' commands.)

Inside the sandbox the agent opens a PR with:
  gitea-pr <base-branch> "<title>" "<body>"
EOF
