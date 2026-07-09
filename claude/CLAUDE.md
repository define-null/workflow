# Working in this sandbox

This environment is wired to a local Gitea instance for code review.

## Conventions

Be concise and write in plain, simple language — distill to what matters; cut preamble,
restated context, narration, and jargon.

- **Code & comments:**:
  - comment only non-obvious decisions and edge cases; don't restate the code.
  - when arranging the functions, prefer top to the bottom flow
- **PRs, commits, docs:** lead with what changed and why; skip filler and the obvious.
- **Responses:** answer directly; cut throat-clearing and recaps. Still flag real risks or
  things the user likely overlooked — briefly.
- **Branches:** name them `claude/<short-description>`.

## Pull requests

For anything PR-related — opening, addressing review feedback, replying to comments,
conflicts — use the **`open-pr` skill** (it has the commands). After opening a PR, watch it
in the **background** (`gitea-pr-watch` via `run_in_background`, never foreground — it would
block you) and loop the review cycle. Don't `git push` to Gitea or build API calls by hand;
credentials are already in `~/.gitea-workflow`.

Run `gitea-version` to see which workflow-repo commit this sandbox was built from (useful when
reporting a tooling problem, so it can be traced to a specific build).
