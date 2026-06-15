# Working in this sandbox

This environment is wired to a local Gitea instance for code review.

## Conventions

Be concise and write in plain, simple language — distill to what matters; cut preamble,
restated context, narration, and jargon.

- **Code & comments:** comment only non-obvious decisions and edge cases; don't restate the code.
- **PRs, commits, docs:** lead with what changed and why; skip filler and the obvious.
- **Responses:** answer directly; cut throat-clearing and recaps. Still flag real risks or
  things the user likely overlooked — briefly.
- **Branches:** name them `claude/<short-description>`.

## Pull requests

Use the **`open-pr` skill** (`~/.claude/skills/open-pr/`) for the whole
PR lifecycle:

- **Open a PR** when asked to open/create/publish one or when a task is ready for review:
  `gitea-pr <base-branch> "<title>" "<body>"`.
- **After the user reviews** (they say they finished reviewing / left comments): run
  `gitea-pr-comments` to read the feedback and conflict status, make changes, commit on
  the same branch, then `gitea-push` to update the PR.

Do not `git push` to Gitea or build API calls by hand — use these commands. Credentials
and the Gitea URL are already configured in `~/.gitea-workflow`. A PR's base branch must
already exist in Gitea.
