#compdef wf
# zsh completion for `wf`.
# Loaded automatically by `source env.sh`, or on its own with:
#   eval "$(wf completion zsh)"     # or: source completions/wf.zsh

_wf() {
  local -a cmds
  cmds=(
    'setup:Create host + agent Gitea credentials -> ./.gitea-workflow'
    'register:Register a repo in Gitea (add gitea remote, push)'
    'build:Build/rebuild the sbx template'
    'new:Spawn a sandbox agent for a repo and attach'
    'sync:Fast-forward a merged branch and push to origin'
    'policy:Manage the Gitea egress rule (allow|deny|show)'
    'wipe:Tear down everything'
    'prune:Remove stopped sbx sandboxes'
    'completion:Print the shell completion script'
    'help:Show help for a command'
    'version:Show the workflow version'
  )

  if (( CURRENT == 2 )); then
    _describe -t commands 'wf command' cmds
    return
  fi

  case "${words[2]}" in
    build)
      _arguments \
        '--claude[build the Claude template]' \
        '--codex[build the Codex template]' \
        '--tag[image tag]:tag:' ;;
    new)
      _arguments \
        '--claude[spawn a Claude agent]' \
        '--codex[spawn a Codex agent]' \
        '--kind[agent kind]:kind:(claude codex)' \
        '--tag[image tag to run]:tag:' \
        '*:name or repo path:_files -/' ;;
    policy)     _values 'action' allow deny show ;;
    completion) _values 'shell' bash zsh ;;
    help)       _describe -t commands 'command' cmds ;;
    register)   _files -/ ;;
    sync)
      # First positional is a branch, second a repo path.
      if (( CURRENT == 3 )); then
        local -a _br
        _br=(${(f)"$(git for-each-ref --format='%(refname:short)' refs/heads 2>/dev/null)"})
        _describe -t branches 'branch' _br
      else
        _files -/
      fi ;;
    *) ;;
  esac
}

# When sourced (not autoloaded from fpath), register the function explicitly.
if (( $+functions[compdef] )); then
  compdef _wf wf
fi
