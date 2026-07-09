#!/bin/bash
# Create host + agent Gitea credentials and save them to ./.gitea-workflow (gitignored).
# Creates a separate agent user per tool ('claude' and 'codex') so each tool's PRs/comments
# are distinct from yours and from each other.

set -euo pipefail
SELF="$(basename "$0")"   # named here so the ERR trap needn't run a command (which resets $?)
trap 'echo "$SELF: unexpected failure at line $LINENO (exit $?)" >&2' ERR

usage() {
  cat <<'EOF'
Create host + agent Gitea credentials and save them to ./.gitea-workflow (gitignored).
A separate agent user is created per tool ('claude' and 'codex') so each tool's PRs/comments
are distinct from yours and from each other.

Usage: gitea-setup.sh <username> <password> [gitea-url]
  username/password   your Gitea admin account (first user from the setup wizard)
  gitea-url           default http://localhost:3000
  GITEA_AGENT_USER    Claude agent username (default claude)
  GITEA_CODEX_USER    Codex  agent username (default codex)
EOF
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CONFIG_FILE="${GITEA_CONFIG:-$SCRIPT_DIR/../.gitea-workflow}"

USER="${1:-}"
PASS="${2:-}"
GITEA_URL="${3:-http://localhost:3000}"
CLAUDE_USER="${GITEA_AGENT_USER:-claude}"   # env name kept for back-compat
CODEX_USER="${GITEA_CODEX_USER:-codex}"

[[ -n "$USER" && -n "$PASS" ]] || { usage >&2; exit 1; }

# Basic-auth request; prints "<body>\n<http_code>".
req() {  # USER PASS METHOD PATH [JSON]
  if [[ -n "${5:-}" ]]; then
    curl --silent --show-error --max-time 30 -w "\n%{http_code}" -u "$1:$2" -X "$3" \
      -H "Content-Type: application/json" -d "$5" "$GITEA_URL/api/v1$4"
  else
    curl --silent --show-error --max-time 30 -w "\n%{http_code}" -u "$1:$2" -X "$3" "$GITEA_URL/api/v1$4"
  fi
}

# (Re)create a token, deleting any same-named one first so re-runs are idempotent.
make_token() {  # USER PASS NAME SCOPES_JSON -> prints sha1
  local resp http body
  req "$1" "$2" DELETE "/users/$1/tokens/$3" >/dev/null 2>&1 || true
  resp=$(req "$1" "$2" POST "/users/$1/tokens" "{\"name\":\"$3\",\"scopes\":$4}") \
    || { echo "Could not reach Gitea at $GITEA_URL — is it running?" >&2; return 1; }
  http=$(printf '%s' "$resp" | tail -1); body=$(printf '%s' "$resp" | sed '$d')
  [[ "$http" == 201 ]] || { echo "Token '$3' for '$1' failed (HTTP $http): $body" >&2; return 1; }
  printf '%s' "$body" | grep -o '"sha1":"[^"]*"' | head -1 | cut -d'"' -f4
}

# Create (or password-reset) an agent user and mint its token. Progress goes to stderr so
# stdout is only the token. @localhost emails are rejected by Gitea, hence @example.com.
# Echoes: the agent token on stdout.
ensure_agent_token() {  # AGENT_USER -> prints token
  local agent_user="$1" agent_email="${1}@example.com" agent_pass resp http presp phttp
  agent_pass="$(openssl rand -base64 24 2>/dev/null || head -c 18 /dev/urandom | base64)"
  resp=$(req "$USER" "$PASS" POST /admin/users \
    "{\"username\":\"$agent_user\",\"email\":\"$agent_email\",\"password\":\"$agent_pass\",\"must_change_password\":false}") \
    || { echo "Could not reach Gitea at $GITEA_URL." >&2; return 1; }
  http=$(printf '%s' "$resp" | tail -1)
  case "$http" in
    201) echo "Created agent user '$agent_user'." >&2 ;;
    422)
      # 422 can mean the user already exists OR the request was rejected (email/password/etc).
      # Only treat it as "exists" if the user is actually retrievable; else surface the real body.
      if [[ "$(req "$USER" "$PASS" GET "/users/$agent_user" | tail -1)" != 200 ]]; then
        echo "Could not create agent user '$agent_user' (HTTP 422): $(printf '%s' "$resp" | sed '$d')" >&2
        return 1
      fi
      echo "Agent user '$agent_user' exists; resetting its password..." >&2
      presp=$(req "$USER" "$PASS" PATCH "/admin/users/$agent_user" \
        "{\"login_name\":\"$agent_user\",\"source_id\":0,\"password\":\"$agent_pass\",\"must_change_password\":false}") \
        || { echo "Could not reach Gitea at $GITEA_URL." >&2; return 1; }
      phttp=$(printf '%s' "$presp" | tail -1)
      [[ "$phttp" =~ ^2 ]] || {
        echo "Failed to reset agent password (HTTP $phttp): $(printf '%s' "$presp" | sed '$d')" >&2
        echo "Fix: 'make wipe_installation' for a clean start." >&2
        return 1; }
      ;;
    *) echo "Failed to create agent user (HTTP $http): $(printf '%s' "$resp" | sed '$d')" >&2; return 1 ;;
  esac

  # write:issue lets the agent post/read both review and issue comments.
  local token
  token=$(make_token "$agent_user" "$agent_pass" workflow-agent '["write:repository","write:issue"]') || {
    echo "Fix: 'make wipe_installation' for a clean start, or reset '$agent_user' in the Gitea UI." >&2
    return 1; }
  [[ -n "$token" ]] || { echo "Empty agent token for '$agent_user'." >&2; return 1; }
  printf '%s' "$token"
}

# Host token (you): create/push repos, add collaborators.
HUMAN_TOKEN=$(make_token "$USER" "$PASS" workflow-host '["write:repository","write:user"]')
[[ -n "$HUMAN_TOKEN" ]] || { echo "Empty host token." >&2; exit 1; }

# One agent identity per tool, so PRs are attributable to Claude vs Codex (and vs you).
CLAUDE_TOKEN=$(ensure_agent_token "$CLAUDE_USER") || exit 1
CODEX_TOKEN=$(ensure_agent_token "$CODEX_USER") || exit 1

umask 077
cat > "$CONFIG_FILE" <<EOF
export GITEA_URL="$GITEA_URL"
export GITEA_USER="$USER"
export GITEA_TOKEN="$HUMAN_TOKEN"
export GITEA_AGENT_USER="$CLAUDE_USER"
export GITEA_AGENT_TOKEN="$CLAUDE_TOKEN"
export GITEA_CODEX_USER="$CODEX_USER"
export GITEA_CODEX_TOKEN="$CODEX_TOKEN"
EOF
chmod 600 "$CONFIG_FILE"

# Store the host token in git's keychain helper so host git push/fetch don't prompt.
# git's credential protocol carries the port IN the host field (e.g. localhost:3000), not as
# a separate attribute — so keep host[:port] intact, or the stored entry won't match on lookup
# and git will prompt anyway.
PROTO="${GITEA_URL%%://*}"; HOSTPORT="${GITEA_URL#*://}"; HOST="${HOSTPORT%%/*}"

keychain_note="Git credentials for $HOST stored in the macOS keychain (git push/fetch won't prompt)."
if ! git config --global credential.helper osxkeychain 2>/dev/null; then
  keychain_note="WARNING: could not configure the git credential helper (non-fatal)."
elif ! {
  echo "protocol=$PROTO"; echo "host=$HOST"
  echo "username=$USER"; echo "password=$HUMAN_TOKEN"; echo
} | git credential approve 2>/dev/null; then
  keychain_note="WARNING: could not store git credentials in the keychain (non-fatal)."
fi

echo "Saved host + agent credentials to $CONFIG_FILE (gitignored)."
echo "$keychain_note"
echo "Next: register repos, then rebuild the template ('make build_sbx_template')."
