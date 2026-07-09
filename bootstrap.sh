#!/bin/bash
# Runs INSIDE the builder sandbox during `make build_sbx_template`, as the agent user,
# just before the snapshot. What it installs is baked into the template.
#
# WORKFLOW_AGENT_KIND (claude|codex) is exported by build-template.sh and selects the
# tool-specific installs; the shared toolchain runs for both. If unset (e.g. run by hand),
# it's detected from whichever CLI is on PATH.
#
# EGRESS: the builder has sbx's default-deny network. Before building, allow the install
# sources (claude update uses downloads.claude.ai, already allowed by default):
#   sbx policy allow network "github.com,*.github.com,raw.githubusercontent.com,objects.githubusercontent.com,registry.npmjs.org,sh.rustup.rs,static.rust-lang.org,deb.debian.org,security.debian.org"

set -euo pipefail
export PATH="$HOME/.local/bin:$PATH"

KIND="${WORKFLOW_AGENT_KIND:-}"
if [[ -z "$KIND" ]]; then
  if command -v claude >/dev/null 2>&1; then KIND=claude
  elif command -v codex >/dev/null 2>&1; then KIND=codex
  else KIND=claude; fi
fi
echo "== bootstrap for agent kind: $KIND =="

echo "== Installing agent-specific tools =="

if [[ "$KIND" == claude ]]; then
  echo "Updating Claude Code..."
  claude update || echo "claude update: skipped/failed (non-fatal)"

  echo "Installing Claude plugins..."
  claude plugin marketplace add obra/superpowers
  claude plugin install superpowers@superpowers-dev

  SKILLS_DIR="$HOME/.claude/skills"
elif [[ "$KIND" == codex ]]; then
  SKILLS_DIR="$HOME/.codex/skills"
else
  echo "Unknown agent kind: $KIND" >&2
  exit 1
fi

# Shared skills for both kinds (same SKILL.md format), into the kind's skills dir.
echo "Installing skills into $SKILLS_DIR..."
mkdir -p "$SKILLS_DIR"
# rust-skills ships SKILL.md + a sibling rules/ dir (NOT the skills/<name>/ layout that
# `npx skills add` copies), so its index is useless without rules/. Clone the whole repo —
# the repo's own documented install — so both files land together.
rm -rf "$SKILLS_DIR/rust-skills"
git clone --depth 1 https://github.com/leonardomso/rust-skills "$SKILLS_DIR/rust-skills"
npx skills add https://github.com/planetscale/database-skills --skill postgres -y

if [[ "$KIND" == codex ]]; then
  codex --enable skills || echo "codex --enable skills: skipped/failed (non-fatal)"
fi

echo "== Installing shared toolchain =="

echo "Installing rustup..."
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y  # adds ~/.cargo/bin to PATH

echo "Installing build tools..."
# pkg-config + libssl-dev let native crates (openssl-sys, etc.) find and link OpenSSL.
sudo apt-get update && sudo apt-get install -y build-essential protobuf-compiler pkg-config libssl-dev

echo "== bootstrap done =="
