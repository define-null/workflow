# bash completion for `wf`.
# Loaded automatically by `source env.sh`, or on its own with:
#   eval "$(wf completion bash)"     # or: source completions/wf.bash
# shellcheck shell=bash
# shellcheck disable=SC2207  # classic COMPREPLY word-splitting is intentional; `mapfile` is bash-4+ only and this must run on macOS bash 3.2

_wf() {
  local cur sub cmds
  COMPREPLY=()
  cur="${COMP_WORDS[COMP_CWORD]}"
  cmds="setup register build new sync policy wipe prune completion help version"

  # First word: the subcommand itself.
  if [[ $COMP_CWORD -eq 1 ]]; then
    COMPREPLY=( $(compgen -W "$cmds" -- "$cur") )
    return
  fi

  sub="${COMP_WORDS[1]}"
  case "$sub" in
    build)      COMPREPLY=( $(compgen -W "--claude --codex --tag" -- "$cur") ) ;;
    new)        COMPREPLY=( $(compgen -W "--claude --codex --kind --tag" -- "$cur") ) ;;
    policy)     COMPREPLY=( $(compgen -W "allow deny show" -- "$cur") ) ;;
    completion) COMPREPLY=( $(compgen -W "bash zsh" -- "$cur") ) ;;
    help)       COMPREPLY=( $(compgen -W "$cmds" -- "$cur") ) ;;
    register)   # sole positional is a repo path
                COMPREPLY=( $(compgen -d -- "$cur") ) ;;
    sync)       # first positional is a branch, second a repo path
                if [[ $COMP_CWORD -eq 2 ]]; then
                  COMPREPLY=( $(compgen -W "$(git for-each-ref --format='%(refname:short)' refs/heads 2>/dev/null)" -- "$cur") )
                else
                  COMPREPLY=( $(compgen -d -- "$cur") )
                fi ;;
    *) ;;
  esac
}

complete -F _wf wf
