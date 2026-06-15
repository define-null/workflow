#!/bin/bash
# Create a Gitea API token and save credentials to ./.gitea-workflow (gitignored).

set -euo pipefail

usage() {
  cat <<'EOF'
Create a Gitea API token and save credentials to ./.gitea-workflow (gitignored).

Usage: gitea-setup.sh <username> <password> [gitea-url]
  gitea-url   Gitea base URL (default http://localhost:3000)
EOF
}
case "${1:-}" in -h|--help) usage; exit 0 ;; esac

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CONFIG_FILE="${GITEA_CONFIG:-$SCRIPT_DIR/../.gitea-workflow}"

USER="${1:-}"
PASS="${2:-}"
GITEA_URL="${3:-http://localhost:3000}"

if [[ -z "$USER" || -z "$PASS" ]]; then
  usage >&2
  exit 1
fi

if ! RESPONSE=$(curl --silent --show-error --max-time 30 -w "\n%{http_code}" \
    -X POST "$GITEA_URL/api/v1/users/$USER/tokens" \
    -u "$USER:$PASS" \
    -H "Content-Type: application/json" \
    -d '{"name": "workflow-token", "scopes": ["write:repository", "write:user"]}'); then
  echo "Could not reach Gitea at $GITEA_URL — is it running?" >&2
  exit 1
fi

HTTP_STATUS=$(printf '%s' "$RESPONSE" | tail -1)
BODY=$(printf '%s' "$RESPONSE" | sed '$d')

if [[ "$HTTP_STATUS" != "201" ]]; then
  echo "Failed to create token (HTTP $HTTP_STATUS). Check credentials and that Gitea is running." >&2
  echo "$BODY" >&2
  exit 1
fi

TOKEN=$(printf '%s' "$BODY" | grep -o '"sha1":"[^"]*"' | head -1 | cut -d'"' -f4) || true
if [[ -z "$TOKEN" ]]; then
  echo "Could not parse a token from the Gitea response:" >&2
  echo "$BODY" >&2
  exit 1
fi

umask 077
cat > "$CONFIG_FILE" <<EOF
export GITEA_URL="$GITEA_URL"
export GITEA_USER="$USER"
export GITEA_TOKEN="$TOKEN"
EOF

# Store the token in git's keychain helper so host git push/fetch don't prompt.
PROTO="${GITEA_URL%%://*}"
HOSTPORT="${GITEA_URL#*://}"
HOST="${HOSTPORT%%/*}"
PORT=""
case "$HOST" in
  *:*) PORT="${HOST##*:}"; HOST="${HOST%%:*}" ;;
esac

keychain_note="Git credentials for $HOST stored in the macOS keychain (git push/fetch won't prompt)."
if ! git config --global credential.helper osxkeychain 2>/dev/null; then
  keychain_note="WARNING: could not configure the git credential helper (non-fatal)."
elif ! {
  echo "protocol=$PROTO"
  echo "host=$HOST"
  [[ -n "$PORT" ]] && echo "port=$PORT"
  echo "username=$USER"
  echo "password=$TOKEN"
  echo
} | git credential approve 2>/dev/null; then
  keychain_note="WARNING: could not store git credentials in the keychain (non-fatal)."
fi

echo "Token created and config saved to $CONFIG_FILE (gitignored)."
echo "$keychain_note"
echo "For SBX agents, bake config into a template: make build_sbx_template"
