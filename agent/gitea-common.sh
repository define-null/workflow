#!/bin/bash
# Shared helpers for the gitea-* agent commands. This file is SOURCED, not executed;
# build-template.sh installs it to /usr/local/lib/gitea-workflow/ (not on PATH).
# shellcheck shell=bash

# Resolve the Gitea repo name. Inside a `git worktree` the checkout dir name != the repo
# name, so prefer an explicit GITEA_REPO or the remote URL (shared across worktrees); fall
# back to the top-level dir name.
gitea_repo_name() {
  if [[ -n "${GITEA_REPO:-}" ]]; then printf '%s\n' "$GITEA_REPO"; return; fi
  local url
  url=$(git remote get-url gitea 2>/dev/null || git remote get-url origin 2>/dev/null || true)
  if [[ -n "$url" ]]; then basename "${url%.git}"; return; fi
  basename "$(git rev-parse --show-toplevel)"
}
