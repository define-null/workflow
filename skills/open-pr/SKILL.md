---
name: open-pr
description: Manage pull requests against the local Gitea instance — open a PR for the current branch, watch for review, then read and address the reviewer's feedback. Use when the user asks to open/create/publish a PR, says a task is ready for review, says they finished reviewing / left comments, or asks you to address PR feedback.
---

# Pull requests (Gitea)

Commands available (credentials/URL are already in `~/.gitea-workflow` — don't set them or
build auth by hand):

- `gitea-pr <base> <title> [body]` — push the current branch and open a PR.
- `gitea-push` — push follow-up commits to update the PR.
- `gitea-api <METHOD> <path> [json]` — authed Gitea API call for this repo, prints raw JSON.
  Paths are relative to the repo, e.g. `gitea-api GET /pulls/5/reviews`.
- `gitea-pr-watch` — block until the reviewer comments (run it in the background). Returns on
  reviewer activity **or** an idle timeout (both exit 0); on timeout just start it again.

Build any JSON body with `jq -n --arg` (as shown below) — never an inline double-quoted
string: backticks or `$(…)` in the text get run by your shell and corrupt the payload.

## Opening a PR

1. Commit on a feature branch named `claude/<short-description>` (not the base branch).
2. `gitea-pr <base-branch> "<title>" "<body>"` — the base must already exist in Gitea, or it
   returns 404. On success it prints `PR created: <url>` — report it.
3. Then watch for the reviewer: start `gitea-pr-watch` as a **background task**
   (`run_in_background`), never foreground (foreground blocks you). It re-invokes you when a
   comment arrives; you stay responsive meanwhile. Loop: handle feedback → push → background
   `gitea-pr-watch` again, until the PR is merged/closed.

## Reading and addressing feedback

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
**in its thread** (below) — keep them.

**Skip resolved threads.** A comment whose `resolver` is non-null is settled — don't
re-edit or reply to it (a reply does *not* reopen it; it just clutters a closed thread).
Act only on comments with `resolver: null`. Leave *resolving* to the reviewer (they close a
thread once they've verified your fix); don't resolve threads yourself. If you genuinely
need to reopen one to push back, `gitea-api POST "/pulls/comments/<id>/unresolve"`.

Comments not authored by you (`$GITEA_USER`) are the reviewer's.

**Inline comments are anchored to a commit + diff position, not a live line.** Each has
`path`, `diff_hunk`, and `original_commit_id`. Handle them like this:

- The commented code is the last line of its `diff_hunk`. When you first read comments your
  `HEAD` *is* `original_commit_id`, so that code is exactly where the hunk shows — confirm
  with `git show <original_commit_id>:<path>` if unsure. Don't trust a line number.
- Address inline comments **bottom-to-top per file, in one pass**, so editing one doesn't
  shift the position of comments you haven't handled yet. Then push once.
- Multi-round review (your `HEAD` has moved past a comment's commit): re-read comments after
  each push so positions are fresh; use `git diff <original_commit_id> HEAD -- <path>` to see
  where the code moved.

For each comment, **reply where it lives** — Gitea keeps two separate streams and only one
threads:

- **Inline review comment** (came from `/pulls/$PR/reviews/$rid/comments`) → reply **in its
  thread** by posting a new review comment anchored to the *same* `path` + `position` +
  `commit_id` as the comment you're answering. Gitea 1.26 has no `in_reply_to`; identical
  anchor == same thread (verified). Posting to `/issues/$PR/comments` instead would detach
  your reply into the flat timeline — that's the wrong place for code feedback.
  ```bash
  # $CPATH/$CPOS/$CSHA are the path, position, commit_id of the comment you're replying to.
  gitea-api POST "/pulls/$PR/reviews" "$(jq -n \
    --arg sha "$CSHA" --arg path "$CPATH" --argjson pos "$CPOS" --arg b "<answer>" \
    '{event:"COMMENT", commit_id:$sha, comments:[{path:$path, new_position:$pos, body:$b}]}')"
  ```
  Use `new_position` for the new-file side (the usual case); for a comment on a *deleted*
  line use `old_position` instead.
- **General conversation comment** (came from `/issues/$PR/comments`, not tied to code) →
  that timeline is flat, so just post a top-level comment:
  ```bash
  gitea-api POST "/issues/$PR/comments" "$(jq -n --arg b "<answer>" '{body:$b}')"
  ```
- **Change request** → edit, commit on the same branch, push (and reply in-thread as above to
  note what you changed):
  ```bash
  git add -A && git commit -m "<what changed>"
  gitea-push
  ```

Then summarize what you changed or answered, and start another background `gitea-pr-watch`.

## Merge conflicts

`gitea-api GET /pulls/$PR | jq .mergeable` is `false` on conflict. Pull the base in (merge,
not rebase — `gitea-push` is a non-force push) and re-push:

```bash
REPO="${GITEA_REPO:-$(basename "$(git remote get-url origin 2>/dev/null || git rev-parse --show-toplevel)" .git)}"
git -c http.extraHeader="Authorization: token $GITEA_TOKEN" fetch "$GITEA_URL/$GITEA_OWNER/$REPO.git" <base-branch>
git merge FETCH_HEAD     # resolve conflicts, git add, git commit
gitea-push
```
