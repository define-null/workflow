# Source this to put the `wf` CLI (and the raw operator scripts) on your PATH, and to
# load shell completion:  source env.sh
# Then run `wf <command>` from anywhere (or the individual new-agent.sh etc.).
# shellcheck shell=bash   # also sourced from zsh; the zsh branches below are intentional

case "${1:-}" in
  -h|--help)
    echo "Usage: source env.sh   # add bin/ + operator/ to PATH and load wf completion"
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

# Prepend bin/ (the `wf` CLI) and operator/ (raw scripts) once, idempotently.
for _wf_p in "$_wf_dir/bin" "$_wf_dir/operator"; do
  case ":$PATH:" in
    *":$_wf_p:"*) ;;
    *) PATH="$_wf_p:$PATH"; export PATH ;;
  esac
done

# Load `wf` completion for the current shell (best-effort; skip if unsupported).
if [ -n "${ZSH_VERSION:-}" ]; then
  [ -r "$_wf_dir/completions/wf.zsh" ] && source "$_wf_dir/completions/wf.zsh"
elif [ -n "${BASH_VERSION:-}" ]; then
  [ -r "$_wf_dir/completions/wf.bash" ] && source "$_wf_dir/completions/wf.bash"
fi

unset _wf_src _wf_dir _wf_p
