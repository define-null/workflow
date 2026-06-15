# Workflow helpers for the Gitea + sbx (Docker Sandboxes) setup.

# Resource the sbx egress POLICY matches on for Gitea.
#
# Asymmetry to be aware of: agents CONNECT to http://host.docker.internal:3000
# (inside a sandbox, "localhost" is the sandbox itself), but the sbx proxy
# canonicalizes that destination and evaluates the policy against "localhost:3000".
# So the allow rule must use localhost:3000, while GITEA_URL stays host.docker.internal:3000.
# (Confirmed empirically 2026-06-15: a rule for host.docker.internal:3000 does NOT match.)
#
# Override on the command line if your proxy reports a different name:
#   make allow_sbx_access_gitea GITEA_RESOURCE=host.docker.internal:3000
GITEA_RESOURCE ?= localhost:3000

# Repo-local file the real Gitea credentials are read from (created by gitea-setup.sh,
# gitignored). Kept in-repo rather than $HOME.
GITEA_CONFIG ?= $(CURDIR)/.gitea-workflow

# Template settings. The token is BAKED into this image (see build-template.sh);
# keep it local -- do not export/share the image.
GITEA_TEMPLATE_AGENT ?= claude
GITEA_TEMPLATE_TAG   ?= gitea-workflow:v1

.PHONY: allow_sbx_access_gitea disallow_sbx_access_gitea show_sbx_gitea_policy \
        build_sbx_template

## Allow sandboxed agents to reach Gitea (and only Gitea) on the host.
allow_sbx_access_gitea:
	sbx policy allow network "$(GITEA_RESOURCE)"

## Remove the Gitea egress allow rule.
disallow_sbx_access_gitea:
	sbx policy rm network --resource "$(GITEA_RESOURCE)"

## Show current sbx network policy rules.
show_sbx_gitea_policy:
	sbx policy ls

## Build the sbx template that bakes Gitea config + helper scripts.
## Override agent/tag: make build_sbx_template GITEA_TEMPLATE_AGENT=codex GITEA_TEMPLATE_TAG=gitea:v2
build_sbx_template:
	GITEA_CONFIG="$(GITEA_CONFIG)" ./operator/build-template.sh "$(GITEA_TEMPLATE_AGENT)" "$(GITEA_TEMPLATE_TAG)"

wipe_installation:
	docker compose down -v
	sbx template rm gitea-workflow:v1
	make disallow_sbx_access_gitea
	rm -f .gitea-workflow && rm -rf .tmp
