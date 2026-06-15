# Source this to put the operator scripts on your PATH:  source env.sh
# Then run `new-agent.sh`, `gitea-register.sh`, etc. from anywhere.
# shellcheck shell=bash   # also sourced from zsh; the zsh branch below is intentional

case "${1:-}" in
  -h|--help)
    echo "Usage: source env.sh   # add operator/ to PATH (then run new-agent.sh etc. anywhere)"
    return 0 2>/dev/null || exit 0
    ;;
esac

# Resolve this file's own directory, whether sourced from bash or zsh.
# Check zsh first: some zsh setups define BASH_SOURCE, but ${BASH_SOURCE[0]} is wrong
# under zsh's 1-indexed arrays.
if [ -n "${ZSH_VERSION:-}" ]; then
  # shellcheck disable=SC2296  # zsh-only expansion (not parsed in bash mode)
  _wf_src="${(%):-%x}"
elif [ -n "${BASH_SOURCE:-}" ]; then
  _wf_src="${BASH_SOURCE[0]}"
else
  _wf_src="$0"
fi
_wf_dir="$(cd "$(dirname "$_wf_src")" && pwd)"

# Prepend operator/ once (idempotent across repeated sourcing).
case ":$PATH:" in
  *":$_wf_dir/operator:"*) ;;
  *) PATH="$_wf_dir/operator:$PATH"; export PATH ;;
esac

unset _wf_src _wf_dir
