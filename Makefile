# sbx egress rule must match the proxy's canonical name (localhost), not the
# host.docker.internal agents connect to — see README "How it works".
GITEA_RESOURCE ?= localhost:3000
# Repo-local credentials (gitignored). The template's baked agent token — keep local.
GITEA_CONFIG ?= $(CURDIR)/.gitea-workflow
GITEA_TEMPLATE_AGENT ?= claude
GITEA_TEMPLATE_TAG ?= gitea-workflow:v1

.PHONY: allow_sbx_access_gitea disallow_sbx_access_gitea show_sbx_gitea_policy \
        build_sbx_template wipe_installation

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

## Wipe everything: Gitea data, template, egress rule, local config.
wipe_installation:
	docker compose down -v
	sbx template rm $(GITEA_TEMPLATE_TAG)
	$(MAKE) disallow_sbx_access_gitea
	rm -f .gitea-workflow && rm -rf .tmp
