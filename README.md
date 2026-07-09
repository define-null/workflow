# AI–Human Code Review Workflow (Gitea + sbx)

Sandboxed AI agents (**Claude Code** or **Codex**) open PRs against a local Gitea; you
review in the Gitea UI, merge, then sync to GitHub. The sandbox gets no host credentials and
no host network — only Gitea's port.

```
sbx agent (claude|codex) → gitea (local) → you review → merge → sync → GitHub (origin)
```

```
┌─────────── your Mac (host) ───────────┐        ┌──── sbx sandbox (Linux) ────┐
│  Gitea (docker compose) :3000         │        │  agent works on a branch    │
│  ./.gitea-workflow  (tokens, ignored) │        │  ~/.gitea-workflow (baked)  │
│  templates: gitea-workflow-claude:v1  │        │  claude → CLAUDE.md + skill │
│             gitea-workflow-codex:v1 ──┼──bake──▶  codex  → ~/.codex/AGENTS.md │
└────────────────────▲──────────────────┘        └──────────────┬──────────────┘
                     │  HTTP :3000 (egress-allowed, token in header)
                     └────────────────────────────────────────────┘
```

Each tool acts as its own Gitea user (`claude`, `codex`), so PRs stay attributable. Both are
driven by the same agent-side `gitea-*` scripts; only the instruction delivery differs (a
Claude skill vs. an inlined `~/.codex/AGENTS.md`, since Codex has no skills).

## Prerequisites

- Docker + [`sbx`](https://docs.docker.com/) (Docker Sandboxes) on the host
- `git`, `curl`, `jq` on the host

## One-time host setup

Run from this repo's directory:

```bash
docker compose up -d                          # Gitea at :3000; data persists in volume gitea_data
# complete the first-run wizard at http://localhost:3000 and create your user
./operator/gitea-setup.sh <user> <pass>       # your token + agent users 'claude' & 'codex' → ./.gitea-workflow
make allow_sbx_access_gitea                    # egress rule (see "localhost vs host.docker.internal")
make build_sbx_template                        # bake the Claude template (gitea-workflow-claude:v1)
make build_sbx_template KIND=codex            # bake the Codex template (skip if you only use Claude)
```

### The `wf` CLI

All host-side operations are also reachable through one command, `wf`, so you don't have to
remember individual script names. `source env.sh` puts `wf` on your `PATH` and loads tab
completion for bash and zsh; then:

```bash
wf setup <user> <pass>     # -> operator/gitea-setup.sh
wf build [--codex]         # -> make build_sbx_template [KIND=codex]
wf policy allow|deny|show  # -> the make egress-policy targets
wf register [repo]         # -> operator/gitea-register.sh
wf new [--codex] [name]    # -> operator/new-agent.sh
wf sync [branch]           # -> operator/gitea-sync.sh
wf wipe                    # -> make wipe_installation
wf prune                   # -> operator/sbx-prune.sh (remove stopped sandboxes)
wf help [command]          # overview, or a command's own --help
```

`wf` is a thin dispatcher — every subcommand forwards to the same `operator/` script or
Makefile target documented below, so behaviour and flags are identical. The individual
scripts stay on `PATH` too (`source env.sh`), so `new-agent.sh`, `gitea-register.sh`, … keep
working. The agent-side `gitea-*` commands run inside the sandbox and are not part of `wf`.

To bake extra plugins, skills, or tools into the template, edit **`bootstrap.sh`** — it runs
in the builder during `make build_sbx_template` with `WORKFLOW_AGENT_KIND` set, so Claude-only
installs (plugins/skills) are guarded while the shared toolchain runs for both. Allow its
install domains in `sbx policy` first (the builder has the same default-deny egress).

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
cd /path/to/repo && /path/to/workflow/operator/new-agent.sh            # Claude (default)
cd /path/to/repo && /path/to/workflow/operator/new-agent.sh --codex    # Codex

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
| `build_sbx_template` | (Re)build a template — `gitea-workflow-<kind>:v1`. Pick the tool with `KIND=claude\|codex`. |

Overridable: `GITEA_RESOURCE` (`localhost:3000`), `GITEA_CONFIG` (`./.gitea-workflow`),
`KIND` (`claude`), `GITEA_TEMPLATE_AGENT` (the kind), `GITEA_TEMPLATE_TAG` (`gitea-workflow-<kind>:v1`).

### Scripts

**`operator/`** — run on the host (project-repo scripts default to the current repo):

| Script | Purpose |
|---|---|
| `gitea-setup.sh <user> <pass> [url]` | Create your token + separate agent users (`claude`, `codex`) and tokens; write `./.gitea-workflow`. |
| `gitea-register.sh [repo]` | Create repo in Gitea, add `gitea` remote, push branch(es), install the squash merge-message template (LFS-skipped). Grants both agent users write. |
| `build-template.sh [agent] [tag]` | Bake config + agent scripts + per-kind instructions into a template (kind from agent name or `WORKFLOW_AGENT_KIND`). |
| `new-agent.sh [--claude\|--codex] [--tag TAG] [name] [repo]` | Spawn a `--clone` sandbox from the matching template + attach (prints the `sbx` commands). |
| `gitea-sync.sh [branch] [repo]` | Fast-forward a merged branch and push to `origin`. |
| `sbx-prune.sh` | Remove all stopped sbx sandboxes (leftovers from finished agents). |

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
2. **Config + token + instructions** — baked into the template (`~/.gitea-workflow`, `gitea-*`
   on `PATH`, plus the PR instructions in the tool's native format). For **Claude**: the
   `open-pr` skill (auto-surfaced by its description) + `~/.claude/CLAUDE.md` (always in
   context). For **Codex** (no skills): the same material inlined in `~/.codex/AGENTS.md`,
   which Codex reads every session. `build-template.sh` bakes the right set per `KIND`.
3. **Wire auth** — token sent as an `Authorization: token` header for both push
   (`git -c http.extraHeader=…`) and API, never embedded in the URL.

**Distinct identities.** You own the repos and review as yourself; each tool acts as its own
Gitea user (`claude` or `codex`, both collaborators). So PRs and comments are attributable —
you can tell Claude's work from Codex's from your own review feedback. In each baked config,
`GITEA_OWNER` is you (the repo namespace) and `GITEA_USER`/`GITEA_TOKEN` are that tool's agent.
Your host token is never baked, and each template carries only its own tool's token.

Two gotchas:

- **`localhost` vs `host.docker.internal`.** Agents connect to `host.docker.internal:3000`
  (in a sandbox `localhost` is the sandbox), but the `sbx` proxy matches policy against
  `localhost` — so the egress rule is `localhost:3000` while `GITEA_URL` stays
  `host.docker.internal:3000`. `build-template.sh` rewrites the baked URL accordingly.
- **Two config files.** The host `./.gitea-workflow` targets `localhost:3000`; the baked
  sandbox copy targets `host.docker.internal:3000`. Same token, different reachable URL.

## Security

- Each **agent** token is baked into its template image layers — keep them local: never
  `sbx template save --output <tar>` to share, and rebuild the affected template after
  rotating a token.
- `./.gitea-workflow` holds every token (host + both agents) in your working tree —
  gitignored, but avoid `git add -f` and directory-wide backups.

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
