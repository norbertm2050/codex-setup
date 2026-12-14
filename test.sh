#!/usr/bin/env bash
set -eo pipefail
export HOME=$(mktemp -d)
trap 'rm -rf "$HOME"' EXIT
unset NVM_DIR NVM_BIN NVM_INC CODEX_HOME ZDOTDIR BASH_ENV
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
snapshot() {
    for f in "$HOME"/.bashrc "$HOME"/.profile "$HOME"/.zshrc; do
        if [[ -f $f ]]; then cksum "$f"; fi
    done
}
bash install.sh
before=$(snapshot)
bash install.sh
[[ $(snapshot) == "$before" ]]
for shell in bash zsh; do
    command -v "$shell" >/dev/null || continue
    "$shell" -ic '
        set -e
        alias codex | grep -F -- --dangerously-bypass-approvals-and-sandbox
        node -v
        npm -v
        command codex --version
        codex-auth --version
        codexresume --version
        command codex features list | grep "^daemon_auto_start.*false"
    '
    "$shell" -ic '. ./test-activate.sh'
done
CODEX_YOLO=0 bash install.sh
bash -ic '! alias codex 2>/dev/null && ! alias claude 2>/dev/null && ! alias agy 2>/dev/null'
