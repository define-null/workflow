---
name: open-pr
description: Manage pull requests against the local Gitea instance — open a PR for the current branch, and after the user reviews, fetch their feedback, address it, and handle merge conflicts. Use when the user asks to open/create/publish a PR, says a task is ready for review, says they finished reviewing / left comments, or asks you to address PR feedback.
---

# Pull requests (Gitea)

This environment has helper commands for the whole PR lifecycle. Credentials and the
Gitea URL are already configured in `~/.gitea-workflow` — do not set them, and do not
`git push` to Gitea or build API calls by hand; use the commands below.

## Opening a PR

1. Commit your work on a **feature branch** named `claude/<short-description>` (not the
   base branch):
   ```bash
   git checkout -b claude/<short-description>   # if not already on one
   git add -A && git commit -m "<message>"
   ```
2. Push and open the PR in one step:
   ```bash
   gitea-pr <base-branch> "<title>" "<body>"
   ```
   - `<base-branch>` is the branch to merge into; it **must already exist in Gitea** or
     the command returns HTTP 404.
   - On success it prints `PR created: <url>` — report that URL to the user.

## After the user reviews

When the user says they finished reviewing, left comments, or asks you to address
feedback:

1. Fetch their feedback (this also reports the PR's conflict status):
   ```bash
   gitea-pr-comments          # uses the open PR for the current branch
   # gitea-pr-comments <n>    # or a specific PR number
   ```
   Comments not authored by you (`$GITEA_USER`) are the reviewer's — those are the feedback
   to address.
2. For each comment, decide:
   - **A change request** → make the change (next steps).
   - **A question or clarification** → reply on the PR instead of editing code:
     ```bash
     gitea-comment <pr> "<answer> (re: <file>:<line>)"
     ```
     Gitea has no threaded inline replies via the API, so reference the file:line you're
     answering. Don't leave a reviewer question unanswered.
3. For change requests: edit, then commit **on the same branch** (the PR tracks it):
   ```bash
   git add -A && git commit -m "<what changed>"
   gitea-push        # update the PR with your follow-up commits
   ```
4. Summarize to the user what you changed or answered for each comment.

When the user says they'll review now, asks you to wait, or asks you to watch the PR, run
`gitea-pr-watch` — it blocks until new comments appear, then prints them so you can act on
them in the same turn. (Don't start it unprompted; it ties up the session, and it only
watches while running, not in the background.)

## Merge conflicts

`gitea-pr-comments` prints a `mergeable:` line. If it says **NO**, the branch conflicts
with its base. Resolve it, then re-push:

```bash
. ~/.gitea-workflow
REPO="$(basename "$(git rev-parse --show-toplevel)")"
git -c http.extraHeader="Authorization: token $GITEA_TOKEN" fetch "$GITEA_URL/$GITEA_OWNER/$REPO.git" <base-branch>
git rebase FETCH_HEAD       # or: git merge FETCH_HEAD
# ... resolve conflicts, git add, git rebase --continue ...
gitea-push
```

If `mergeable:` says **unknown**, Gitea is still computing it — re-run `gitea-pr-comments`
in a moment.
