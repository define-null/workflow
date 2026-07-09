# Working in this sandbox

This environment is wired to a local Gitea instance for code review. Codex has no "skills",
so the pull-request commands are documented inline below (Claude gets the same material as
the `open-pr` skill).

## Conventions

Be concise and write in plain, simple language — distill to what matters; cut preamble,
restated context, narration, and jargon.

- **Code & comments:**
  - comment only non-obvious decisions and edge cases; don't restate the code.
  - when arranging the functions, prefer top to the bottom flow.
- **PRs, commits, docs:** lead with what changed and why; skip filler and the obvious.
- **Responses:** answer directly; cut throat-clearing and recaps. Still flag real risks or
  things the user likely overlooked — briefly.
- **Branches:** name them `codex/<short-description>`.

Run `gitea-version` to see which workflow-repo commit this sandbox was built from (useful when
reporting a tooling problem, so it can be traced to a specific build).

## Pull requests (Gitea)

Credentials/URL are already in `~/.gitea-workflow` — don't set them or build auth by hand.
Don't `git push` to Gitea or hand-build API calls. Commands available:

- `gitea-pr <base> <title> [body]` — push the current branch and open a PR.
- `gitea-push` — push follow-up commits to update the PR.
- `gitea-api <METHOD> <path> [json]` — authed Gitea API call for this repo, prints raw JSON.
  Paths are relative to the repo, e.g. `gitea-api GET /pulls/5/reviews`.
- `gitea-pr-watch` — block until the reviewer comments. Returns on reviewer activity **or** an
  idle timeout (both exit 0); on timeout just start it again. Run it in the background, never
  foreground (foreground blocks you).

Build any JSON body with `jq -n --arg` (as shown below) — never an inline double-quoted
string: backticks or `$(…)` in the text get run by your shell and corrupt the payload.

### Opening a PR

1. Commit on a feature branch named `codex/<short-description>` (not the base branch).
2. `gitea-pr <base-branch> "<title>" "<body>"` — the base must already exist in Gitea, or it
   returns 404. On success it prints `PR created: <url>` — report it.
3. Then watch for the reviewer by running `gitea-pr-watch` in the **background**. Loop: handle
   feedback → push → background `gitea-pr-watch` again, until the PR is merged/closed.

### Reading and addressing feedback

Find the PR and read both comment streams with `gitea-api` + `jq`:

```bash
PR=$(gitea-api GET "/pulls?state=open&limit=50" \
     | jq -r --arg b "$(git rev-parse --abbrev-ref HEAD)" 'map(select(.head.ref==$b))|.[0].number')
gitea-api GET "/pulls/$PR"            | jq '{state, mergeable, html_url}'   # status + conflict
gitea-api GET "/issues/$PR/comments"  | jq -r '.[]|"[\(.user.login)] \(.body)"'   # conversation
for rid in $(gitea-api GET "/pulls/$PR/reviews" | jq -r '.[].id'); do            # inline threads
  gitea-api GET "/pulls/$PR/reviews/$rid/comments" \
    | jq -r '.[]|"#\(.id) \(if .resolver then "[RESOLVED] " else "" end)\(.path) pos=\(.position) commit=\(.commit_id[0:8]) [\(.user.login)] \(.body)"'
done
```

The `path`, `position`, and `commit_id` on each inline comment are what you need to reply
**in its thread** — keep them.

**Skip resolved threads.** A comment whose `resolver` is non-null is settled — don't re-edit
or reply to it. Act only on comments with `resolver: null`. Leave *resolving* to the reviewer;
don't resolve threads yourself. To reopen one to push back:
`gitea-api POST "/pulls/comments/<id>/unresolve"`.

Comments not authored by you (`$GITEA_USER`) are the reviewer's.

**Inline comments are anchored to a commit + diff position, not a live line.** Each has
`path`, `diff_hunk`, and `original_commit_id`:

- The commented code is the last line of its `diff_hunk`. Confirm with
  `git show <original_commit_id>:<path>` if unsure. Don't trust a line number.
- Address inline comments **bottom-to-top per file, in one pass**, so editing one doesn't
  shift the position of comments you haven't handled yet. Then push once.
- Multi-round review (your `HEAD` moved past a comment's commit): re-read comments after each
  push so positions are fresh; use `git diff <original_commit_id> HEAD -- <path>` to see where
  the code moved.

For each comment, **reply where it lives** — Gitea keeps two separate streams and only one
threads:

- **Inline review comment** (from `/pulls/$PR/reviews/$rid/comments`) → reply **in its thread**
  by posting a new review comment anchored to the *same* `path` + `position` + `commit_id`.
  Gitea 1.26 has no `in_reply_to`; identical anchor == same thread.
  ```bash
  # $CPATH/$CPOS/$CSHA are the path, position, commit_id of the comment you're replying to.
  gitea-api POST "/pulls/$PR/reviews" "$(jq -n \
    --arg sha "$CSHA" --arg path "$CPATH" --argjson pos "$CPOS" --arg b "<answer>" \
    '{event:"COMMENT", commit_id:$sha, comments:[{path:$path, new_position:$pos, body:$b}]}')"
  ```
  Use `new_position` for the new-file side (the usual case); for a comment on a *deleted* line
  use `old_position` instead.
- **General conversation comment** (from `/issues/$PR/comments`, not tied to code) → that
  timeline is flat, so just post a top-level comment:
  ```bash
  gitea-api POST "/issues/$PR/comments" "$(jq -n --arg b "<answer>" '{body:$b}')"
  ```
- **Change request** → edit, commit on the same branch, push (and reply in-thread to note what
  you changed):
  ```bash
  git add -A && git commit -m "<what changed>"
  gitea-push
  ```

Then summarize what you changed or answered, and start another background `gitea-pr-watch`.

### Merge conflicts

`gitea-api GET /pulls/$PR | jq .mergeable` is `false` on conflict. Pull the base in (merge,
not rebase — `gitea-push` is a non-force push) and re-push:

```bash
REPO="${GITEA_REPO:-$(basename "$(git remote get-url origin 2>/dev/null || git rev-parse --show-toplevel)" .git)}"
git -c http.extraHeader="Authorization: token $GITEA_TOKEN" fetch "$GITEA_URL/$GITEA_OWNER/$REPO.git" <base-branch>
git merge FETCH_HEAD     # resolve conflicts, git add, git commit
gitea-push
```
