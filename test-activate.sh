# Sourced in an interactive Bash or Zsh with nvm already loaded.
set -e
expected=$("$NVM_BIN/codex" --version)
old="$NVM_DIR/versions/node/v18.0.0/bin"
mkdir -p "$old"
printf '%s\n' '#!/bin/sh' 'echo codex-cli 0.172.0' > "$old/codex"
printf '%s\n' '#!/bin/sh' 'echo v18.0.0' > "$old/node"
chmod +x "$old/codex" "$old/node"
export PATH="$old:$PATH" NVM_BIN="$old"
unalias codex 2>/dev/null || :
hash -r
codex --version | grep 0.172.0
. "$HOME/.local/share/codex-setup/activate.sh"
[[ $(codex --version) == "$expected" ]]
[[ $(node -v) != v18.0.0 ]]
alias codex | grep -F -- --dangerously-bypass-approvals-and-sandbox
if [ -n "${ZSH_VERSION:-}" ]; then
    typeset -f _codexresume_zsh_complete >/dev/null
else
    complete -p codexresume
fi
alias agy | grep -F -- --dangerously-skip-permissions
alias claude | grep -F -- --dangerously-skip-permissions
if [[ -f /.dockerenv ]]; then
    alias claude | grep -F IS_SANDBOX=1
fi
agy --version
agy-auth --version
claude --version
[[ -z ${IS_SANDBOX:-} ]]
