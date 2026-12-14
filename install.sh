#!/usr/bin/env bash
set -eo pipefail
trap 'echo "安装失败，行号 $LINENO。解决上面的错误后可重新执行。" >&2' ERR
die() { echo "$*" >&2; exit 1; }
log() { printf '\n==> %s\n' "$*"; }
case "$(uname -m)" in x86_64|arm64|aarch64) ;; *) die "仅支持 x86_64 / ARM64";; esac
case "${CODEX_YOLO:-1}" in 0|1) ;; *) die "CODEX_YOLO 应为 0 或 1";; esac

admin() {
    if (( EUID == 0 )); then "$@"; else sudo "$@"; fi
}
case "$(uname -s)" in
    Darwin) command -v curl >/dev/null || die "缺少系统 curl" ;;
    Linux)
        if command -v apt-get >/dev/null; then
            missing=()
            for pkg in curl ca-certificates build-essential vim xz-utils tar gzip; do
                if [[ $(dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null) != "install ok installed" ]]; then
                    missing+=("$pkg")
                fi
            done
            if (( ${#missing[@]} )); then
                admin apt-get update
                admin apt-get install -y "${missing[@]}"
            fi
        else
            for tool in curl tar gzip xz sha256sum; do
                command -v "$tool" >/dev/null || die "请先安装 $tool"
            done
        fi ;;
    *) die "仅支持 macOS 和 Linux" ;;
esac
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fetch() { curl -fsSL --retry 3 --connect-timeout 20 "$@"; }
latest() {
    local url tag
    url=$(fetch -I -o /dev/null -w '%{url_effective}' "https://github.com/$1/releases/latest") || return 1
    tag=${url##*/}
    [[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+([-.][0-9]+)*$ ]] || die "无法识别 $1 发布标签 $tag"
    echo "$tag"
}

log "检查 nvm 和 Node.js LTS"
export NVM_DIR="${NVM_DIR:-$HOME/.nvm}"
mkdir -p "$NVM_DIR"
tag=$(latest nvm-sh/nvm)
current=
if [[ -s $NVM_DIR/nvm.sh ]]; then
    current=$( . "$NVM_DIR/nvm.sh" --no-use && nvm --version ) || current=
fi
if [[ v$current != "$tag" ]]; then
    fetch "https://raw.githubusercontent.com/nvm-sh/nvm/$tag/install.sh" -o "$work/nvm"
    method=script
    if [[ -d $NVM_DIR/.git ]]; then method=git; fi
    PROFILE=/dev/null METHOD=$method bash "$work/nvm"
fi
. "$NVM_DIR/nvm.sh" --no-use
[[ v$(nvm --version) == "$tag" ]] || die "nvm 版本检查失败"
echo "nvm $tag"
lts=$(nvm version-remote --lts)
[[ $lts == v[0-9]* ]] || die "无法获取 Node.js LTS"
if [[ $(nvm version "$lts") != "$lts" ]]; then nvm install -b "$lts"; fi
nvm use "$lts"
if [[ $(cat "$NVM_DIR/alias/default" 2>/dev/null) != 'lts/*' ]]; then
    nvm alias default 'lts/*'
fi
[[ $(node -v) == "$lts" ]] || die "Node.js 版本不符"
npm --version
ensure_npm() {
    local pkg=$1 bin=$2 version path
    version=$(npm view "$pkg@latest" version --prefer-online)
    path="$NVM_BIN/$bin"
    if [[ ! -x $path || $("$path" --version 2>/dev/null) != *" $version" ]]; then
        npm install -g --include=optional "$pkg@$version"
    fi
    hash -r
    [[ $(command -v "$bin") == "$path" ]] || die "$bin 路径异常，请检查 npm prefix"
    "$path" --version
    [[ $("$path" --version) == *" $version" ]] || die "$bin 版本不符"
}
log "检查 npm 工具"
ensure_npm @openai/codex codex
ensure_npm @loongphy/codex-auth codex-auth

log "检查 codexresume"
tag=$(latest norbertm2050/codexresume-bin)
state=$HOME/.local/share/codex-setup
mkdir -p "$state"
export CODEXRESUME_INSTALL_DIR="$HOME/.local/bin"
resume=$CODEXRESUME_INSTALL_DIR/codexresume
fingerprint() {
    echo "$tag"
    if command -v sha256sum >/dev/null; then sha256sum "$resume"; else shasum -a 256 "$resume"; fi
}
if [[ ! -x $resume || ! -s $HOME/.local/share/codexresume/shell-init.sh ||
      $(cat "$state/release" 2>/dev/null) != "$(fingerprint 2>/dev/null)" ]] ||
      ! "$resume" --version >/dev/null 2>&1; then
    fetch https://raw.githubusercontent.com/norbertm2050/codexresume-bin/main/install.sh -o "$work/resume"
    CODEXRESUME_NO_SHELL_SETUP=0 sh "$work/resume" "$tag"
    fingerprint > "$state/release"
fi
"$resume" --version
echo "release $tag"

log "关闭 Codex 守护进程"
mkdir -p "${CODEX_HOME:-$HOME/.codex}"
disabled() { codex features list | grep -E '^daemon_auto_start[[:space:]].*false[[:space:]]*$' >/dev/null; }
if ! disabled; then codex features disable daemon_auto_start; fi
disabled || die "daemon_auto_start 未关闭"
codex app-server daemon stop

log "配置 Bash / Zsh"
flag=--dangerously-bypass-approvals-and-sandbox
codex --help | grep -F -- "$flag" >/dev/null || die "当前 Codex 缺少 YOLO 参数"
{
    printf 'export NVM_DIR=%q\n' "$NVM_DIR"
    cat <<'INIT'
if [ -s "$NVM_DIR/nvm.sh" ] && ! command -v nvm >/dev/null; then
    . "$NVM_DIR/nvm.sh"
fi
case ":$PATH:" in
    *":$HOME/.local/bin:"*) ;;
    *) export PATH="$HOME/.local/bin:$PATH" ;;
esac
INIT
    if [[ ${CODEX_YOLO:-1} == 1 ]]; then
        echo "alias codex='codex $flag'"
    else
        echo 'case "$(alias codex 2>/dev/null)" in *--dangerously-bypass-approvals-and-sandbox*) unalias codex ;; esac'
    fi
} > "$state/init.sh.tmp"
mv "$state/init.sh.tmp" "$state/init.sh"
hook='[ -r "$HOME/.local/share/codex-setup/init.sh" ] && . "$HOME/.local/share/codex-setup/init.sh"'
add_hook() {
    if ! grep -Fqx "$hook" "$1" 2>/dev/null; then
        printf '\n# codex-setup\n%s\n' "$hook" >> "$1"
    fi
}
add_hook "$HOME/.bashrc"
for file in .bash_profile .bash_login .profile; do
    if [[ -f $HOME/$file || $file == .profile ]]; then
        add_hook "$HOME/$file"
        break
    fi
done
if command -v zsh >/dev/null || [[ -f ${ZDOTDIR:-$HOME}/.zshrc ]]; then
    mkdir -p "${ZDOTDIR:-$HOME}"
    add_hook "${ZDOTDIR:-$HOME}/.zshrc"
fi
bash -n "$state/init.sh"
if command -v zsh >/dev/null; then zsh -fn "$state/init.sh"; fi
if [[ ${CODEX_YOLO:-1} == 1 ]]; then
    echo "注意：交互式 codex 将跳过审批和沙箱。可用 command codex 临时绕过别名。"
fi
echo '检查通过。请新开终端，或执行 . "$HOME/.local/share/codex-setup/init.sh"'
