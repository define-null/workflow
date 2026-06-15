#!/bin/bash
# Runs INSIDE the builder sandbox during `make build_sbx_template`, as the agent user,
# just before the snapshot. What it installs is baked into the template.
#
# EGRESS: the builder has sbx's default-deny network. Before building, allow the install
# sources (claude update uses downloads.claude.ai, already allowed by default):
#   sbx policy allow network "github.com,*.github.com,raw.githubusercontent.com,objects.githubusercontent.com,registry.npmjs.org,sh.rustup.rs,static.rust-lang.org,deb.debian.org,security.debian.org"

set -euo pipefail
export PATH="$HOME/.local/bin:$PATH"   # so `claude` / `npx` are found

echo "== Updating Claude Code =="
claude update || echo "claude update: skipped/failed (non-fatal)"

echo "== Installing the superpowers plugin =="
claude plugin marketplace add obra/superpowers
claude plugin install superpowers@superpowers-dev

echo "== Installing rust-skills =="
# Clone + copy (the `npx skills add` tool is an interactive multi-select that installs
# nothing in a non-TTY build). Drops all skills into ~/.claude/skills/.
rust_tmp="$(mktemp -d)"
git clone --depth 1 https://github.com/zhanghandong/rust-skills "$rust_tmp"
mkdir -p "$HOME/.claude/skills"
cp -r "$rust_tmp"/skills/* "$HOME/.claude/skills/"
rm -rf "$rust_tmp"

echo "== Installing rustup =="
# -y for non-interactive; it adds ~/.cargo/bin to PATH via the shell profile.
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y

echo "== Installing build tools (gcc/make linker, protoc) =="
# build-essential gives gcc/cc that rustc needs to link native crates.
sudo apt-get update && sudo apt-get install -y build-essential protobuf-compiler

echo "== bootstrap done =="
