# AI–Human Code Review Workflow (Gitea + sbx)

Sandboxed AI agents open PRs against a local Gitea; you review in the Gitea UI, merge,
then sync to GitHub. The sandbox gets no host credentials and no host network — only
Gitea's port.

```
sbx agent → gitea (local) → you review → merge → sync → GitHub (origin)
```

```
┌─────────── your Mac (host) ───────────┐        ┌──── sbx sandbox (Linux) ────┐
│  Gitea (docker compose) :3000         │        │  agent works on a branch    │
│  ./.gitea-workflow  (token, ignored)  │        │  ~/.gitea-workflow (baked)  │
│  template: gitea-workflow:v1 ─────────┼──bake──▶  gitea-pr + open-pr skill   │
└────────────────────▲──────────────────┘        └──────────────┬──────────────┘
                     │  HTTP :3000 (egress-allowed, token in header)
                     └────────────────────────────────────────────┘
```

## Prerequisites

- Docker + [`sbx`](https://docs.docker.com/) (Docker Sandboxes) on the host
- `git`, `curl`, `jq` on the host

## One-time host setup

Run from this repo's directory:

```bash
docker compose up -d                          # Gitea at :3000; data persists in volume gitea_data
# complete the first-run wizard at http://localhost:3000 and create your user
./operator/gitea-setup.sh <user> <pass>       # your token + a separate agent user 'claude' → ./.gitea-workflow
make allow_sbx_access_gitea                    # egress rule (see "localhost vs host.docker.internal")
make build_sbx_template                        # bake config + scripts + skill into the template
```

Optional: `source env.sh` to put `operator/` on your `PATH`, then drop the path prefix
(`new-agent.sh`, `gitea-register.sh`, …).

To bake extra Claude plugins, skills, or tools into the template, edit **`bootstrap.sh`** —
it runs in the builder during `make build_sbx_template`. Allow its install domains in
`sbx policy` first (the builder has the same default-deny egress).

## Register a repo (once per repo)

Every repo you want agents to work on must be registered in Gitea first:

```bash
./operator/gitea-register.sh /path/to/repo    # create repo in Gitea, add `gitea` remote, push
```

It gains a `gitea` remote alongside `origin` (GitHub, untouched). You're prompted to push
the **current branch** (the agent's base) or the **whole repo**; set `GITEA_PUSH_SCOPE=branch|all`
to skip the prompt. LFS blobs are never uploaded (`--no-verify`) — this repo reviews code,
not binaries — so pushes don't stall on large or missing LFS objects.

It also installs `.gitea/default_merge_message/SQUASH_TEMPLATE.md` on the base branch so a
PR merge (Gitea defaults to **squash** here, set in `docker-compose.yml`) yields a clean
commit — the PR title and description, without Gitea's `Reviewed-on:`/`Reviewed-by:` trailers.

## Per-task flow

```bash
# 1. spawn an agent — run from inside a registered repo (add a name arg for a second agent)
cd /path/to/repo && /path/to/workflow/operator/new-agent.sh

# 2. agent opens a PR (inside the sandbox, via the open-pr skill)
gitea-pr <base-branch> "<title>" "<body>"

# 3. review in the Gitea UI; when done, tell the agent

# 4. agent addresses feedback (inside the sandbox) — the open-pr skill reads the review
#    threads with gitea-api, replies in-thread, and pushes
gitea-push               # push follow-ups; the open PR updates

# 5. after merging in Gitea, sync to GitHub (from the host repo)
./operator/gitea-sync.sh <branch>
```

Worth knowing:

- `new-agent.sh` makes a uniquely-named `--clone` sandbox — read-only clone, host tree
  untouched, commits reach you via Gitea (or the `sandbox-<name>` remote). `GITEA_SBX_CLONE=0`
  bind-mounts instead. Run it again for parallel agents on one repo.
- The PR's **base branch must already exist in Gitea**, or PR creation returns 404 (the
  push still succeeds independently).
- `mergeable: false` from `gitea-api GET /pulls/<n>` means a conflict — the agent merges the
  base in and re-pushes (a non-force update).

## Reference

### Makefile

| Target | Purpose |
|---|---|
| `allow_sbx_access_gitea` / `disallow_sbx_access_gitea` | Add / remove the Gitea egress allow rule. |
| `show_sbx_gitea_policy` | Show current `sbx` network policy. |
| `build_sbx_template` | (Re)build the `gitea-workflow:v1` template. |

Overridable: `GITEA_RESOURCE` (`localhost:3000`), `GITEA_CONFIG` (`./.gitea-workflow`),
`GITEA_TEMPLATE_AGENT` (`claude`), `GITEA_TEMPLATE_TAG` (`gitea-workflow:v1`).

### Scripts

**`operator/`** — run on the host (project-repo scripts default to the current repo):

| Script | Purpose |
|---|---|
| `gitea-setup.sh <user> <pass> [url]` | Create your token + a separate agent user (`claude`) and token; write `./.gitea-workflow`. |
| `gitea-register.sh [repo]` | Create repo in Gitea, add `gitea` remote, push branch(es), install the squash merge-message template (LFS-skipped). |
| `build-template.sh [agent] [tag]` | Bake config + agent scripts + skills into a template. |
| `new-agent.sh [name] [repo]` | Spawn a `--clone` sandbox from the template + attach (prints the `sbx` commands). |
| `gitea-sync.sh [branch] [repo]` | Fast-forward a merged branch and push to `origin`. |

**`agent/`** — baked into the sandbox, on `PATH`, driven by the `open-pr` skill:

| Command | Purpose |
|---|---|
| `gitea-pr <base> <title> [body]` | Push current branch + open a PR. |
| `gitea-push [repo]` | Push follow-up commits to update an open PR. |
| `gitea-api <method> <path> [json]` | Authed Gitea API call for the repo — read/post comments, reviews, etc. |
| `gitea-pr-watch [pr] [interval] [timeout]` | Background-poll until reviewer activity (exits 0 on activity **or** idle timeout — re-arm). |
| `gitea-version` | Print the workflow-repo commit this template was built from. |

Reading and addressing review comments is the agent's job (via `gitea-api` + `git`), driven
by the `open-pr` skill — there's no comment-formatting script, because a line number isn't a
stable anchor (comments are tied to a commit + diff position).

## How it works

Three independent layers:

1. **Network egress** — `sbx` default-denies egress; `make allow_sbx_access_gitea` opens
   Gitea's port only. Required even with the token baked in (the agent still makes live
   HTTP calls).
2. **Config + token + skill** — baked into the template (`~/.gitea-workflow`, `gitea-*` on
   `PATH`, the `open-pr` skill, `~/.claude/CLAUDE.md`). The skill is auto-surfaced by its
   description; `CLAUDE.md` (always in context) reinforces it.
3. **Wire auth** — token sent as an `Authorization: token` header for both push
   (`git -c http.extraHeader=…`) and API, never embedded in the URL.

**Two identities.** You own the repos and review as yourself; the agent acts as a separate
Gitea user (`claude`, a collaborator). So PRs and comments are attributable — the agent
can tell your review feedback from its own. In the baked config, `GITEA_OWNER` is you (the
repo namespace) and `GITEA_USER`/`GITEA_TOKEN` are the agent. Your host token is never baked.

Two gotchas:

- **`localhost` vs `host.docker.internal`.** Agents connect to `host.docker.internal:3000`
  (in a sandbox `localhost` is the sandbox), but the `sbx` proxy matches policy against
  `localhost` — so the egress rule is `localhost:3000` while `GITEA_URL` stays
  `host.docker.internal:3000`. `build-template.sh` rewrites the baked URL accordingly.
- **Two config files.** The host `./.gitea-workflow` targets `localhost:3000`; the baked
  sandbox copy targets `host.docker.internal:3000`. Same token, different reachable URL.

## Security

- The **agent** token is baked into the template image layers — keep it local: never
  `sbx template save --output <tar>` to share, and rebuild after rotating it.
- `./.gitea-workflow` holds both tokens in your working tree — gitignored, but avoid
  `git add -f` and directory-wide backups.

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `access token must have a scope` | Gitea 1.23+ needs token scopes — handled by `gitea-setup.sh`. |
| `Blocked by network policy: domain localhost:3000` | Egress rule missing/mis-keyed — `make allow_sbx_access_gitea` (rule is `localhost:3000`). |
| `401 invalid token` from a sandbox | `$GITEA_URL`/token unset (`. ~/.gitea-workflow` first), or rebuild the template. |
| Push works but PR returns `404` | Base branch doesn't exist in Gitea — use an existing base. |
| `curl` prints `000` | No connection — usually `$GITEA_URL` is empty (config not sourced). |
| Script changes not reflected in the sandbox | The template is a snapshot — re-run `make build_sbx_template`. |
| `gitea-sync.sh` "fast-forward failed" | Branch diverged after merge — inspect `git log HEAD..gitea/<branch> --oneline`. |
| Lost the API token | Re-run `gitea-setup.sh` (delete the old one at `/user/settings/applications`). |
