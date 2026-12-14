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
# Network settings are scoped to each attempt. Never persist proxy URLs.
direct() {
    unset http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY
    unset npm_config_proxy npm_config_https_proxy NPM_CONFIG_PROXY NPM_CONFIG_HTTPS_PROXY
    export no_proxy='*' NO_PROXY='*' npm_config_noproxy='*'
    export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=http.proxy GIT_CONFIG_VALUE_0=''
}

choose_routes() {
    local region=${CODEX_NETWORK:-auto} location proxy
    proxy=${https_proxy:-${HTTPS_PROXY:-${all_proxy:-${ALL_PROXY:-${http_proxy:-${HTTP_PROXY:-}}}}}}
    if [[ $region == auto ]]; then
        location=$(curl -q --noproxy '*' -fsS --connect-timeout 3 --max-time 5 \
            https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null |
            awk -F= '/^loc=[A-Z][A-Z]$/ {print $2}') || location=
        echo "直连出口地区：${location:-未知}（仅检测一次）" >&2
        if [[ $location == CN ]]; then region=cn; else region=global; fi
    fi
    github_routes=direct
    case $region in
        cn) package_routes="mirror direct" ;;
        global) package_routes="direct mirror" ;;
        proxy) [[ -n $proxy ]] || die "未设置代理环境变量"
               package_routes=proxy; github_routes=proxy ;;
        *) die "CODEX_NETWORK 支持 auto / cn / global / proxy" ;;
    esac
    if [[ -n $proxy && $region != proxy ]]; then
        package_routes="$package_routes proxy"
        github_routes="$github_routes proxy"
    fi
    case ${CODEX_GITHUB:-auto} in
        auto) ;;
        proxy) [[ -n $proxy ]] || die "CODEX_GITHUB=proxy 需要先导出代理环境变量"
               github_routes=proxy ;;
        *) die "CODEX_GITHUB 支持 auto / proxy" ;;
    esac
    if [[ -n $proxy ]]; then
        github_routes="$github_routes retry"
        case ${all_proxy:-$ALL_PROXY} in
            socks5://*|socks5h://*) github_routes="$github_routes socks" ;;
        esac
    fi
}

attempt() (
    local route=$1
    shift
    if [[ $route != direct && $route != mirror ]]; then
        if [[ $route == retry ]]; then sleep 1; fi
        if [[ $route == socks ]]; then
            local socks=${all_proxy:-$ALL_PROXY}
            export https_proxy="socks5h://${socks#*://}"
        fi
        export SETUP_HTTP1=1
        export https_proxy="${https_proxy:-${HTTPS_PROXY:-${all_proxy:-${ALL_PROXY:-${http_proxy:-$HTTP_PROXY}}}}}"
        export npm_config_https_proxy="$https_proxy"
        unset NO_PROXY no_proxy
    else
        direct
    fi
    if [[ $route == mirror ]]; then
        export NVM_NODEJS_ORG_MIRROR=https://npmmirror.com/mirrors/node
        export npm_config_registry=https://registry.npmmirror.com
    else
        export NVM_NODEJS_ORG_MIRROR=https://nodejs.org/dist
        export npm_config_registry=https://registry.npmjs.org
    fi
    "$@"
)

try_routes() {
    local routes=$1 label=$2 route start
    shift 2
    for route in $routes; do
        start=$SECONDS
        echo "→ $label [$route]" >&2
        if attempt "$route" "$@"; then
            echo "✓ $label [$route] $((SECONDS-start))s" >&2
            return 0
        fi
        echo "× $label [$route] 失败，耗时 $((SECONDS-start))s" >&2
    done
    echo "$label 所有可用线路均失败" >&2
    return 1
}

# BEGIN downloads
choose_routes
# Apply timeouts to curl calls made by the upstream installers as well.
export SETUP_REAL_CURL="$(type -P curl)"
cat > "$work/curl" <<'CURL'
#!/bin/sh
if [ "${SETUP_HTTP1:-}" = 1 ]; then set -- "$@" --http1.1; fi
limit=300
for arg in "$@"; do
    case "$arg" in
        https://github.com/norbertm2050/codexresume-bin/releases/download/*)
            limit=60
            printf '  下载 %s（单次最多 %ss）\n' "${arg##*/}" "$limit" >&2
            set -- "$@" --no-silent --progress-bar
            break ;;
    esac
done
exec "$SETUP_REAL_CURL" -q "$@" --connect-timeout 6 --speed-limit 16384 --speed-time 20 --max-time "$limit" --retry 0
CURL
chmod +x "$work/curl"
export PATH="$work:$PATH"
export GIT_HTTP_LOW_SPEED_LIMIT=16384 GIT_HTTP_LOW_SPEED_TIME=20
fetch() { try_routes "$github_routes" GitHub curl -fsSL "$@"; }
release_tag() {
    local url tag json
    if json=$(curl -fsSL "https://api.github.com/repos/$1/releases/latest"); then
        tag=$(printf '%s\n' "$json" | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
        if [[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+([-.][0-9]+)*$ ]]; then
            echo "$tag"
            return 0
        fi
    fi
    # Only read the redirect, without fetching the release page.
    url=$(curl -fsS -I -o /dev/null -w '%{redirect_url}' "https://github.com/$1/releases/latest") || return 1
    tag=${url##*/}
    [[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+([-.][0-9]+)*$ ]] || return 1
    echo "$tag"
}

latest() { try_routes "$github_routes" "$1" release_tag "$1"; }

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
    try_routes "$github_routes" nvm env PROFILE=/dev/null METHOD="$method" bash "$work/nvm"
fi
. "$NVM_DIR/nvm.sh" --no-use
[[ v$(nvm --version) == "$tag" ]] || die "nvm 版本检查失败"
echo "nvm $tag"
node_lts() {
    local target
    target=$(nvm version-remote --lts) || return 1
    [[ $target =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
    if [[ $(nvm version "$target") != "$target" ]]; then
        nvm install -b "$target" || return 1
    fi
    echo "$target" > "$work/lts"
}
try_routes "$package_routes" "Node.js LTS" node_lts
lts=$(cat "$work/lts")
nvm use "$lts"
if [[ $(cat "$NVM_DIR/alias/default" 2>/dev/null) != 'lts/*' ]]; then
    nvm alias default 'lts/*'
fi
[[ $(node -v) == "$lts" ]] || die "Node.js 版本不符"
npm --version

npm_package() {
    local pkg=$1 path=$NVM_BIN/$2 version installed timer result=0
    export npm_config_fetch_retries=0 npm_config_progress=false npm_config_update_notifier=false
    export npm_config_audit=false npm_config_fund=false
    version=$(npm view "$pkg@latest" version --prefer-online --fetch-timeout=15000) || return 1
    [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
    installed=$("$path" --version 2>/dev/null) || installed=
    installed=${installed%% (Claude Code)}
    installed=${installed##* }
    if [[ $installed == "$version" ]]; then
        echo "$pkg $version 已安装"
        return 0
    fi
    if [[ $installed =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] &&
        node -e 'const [a,b]=process.argv.slice(1).map(v=>v.split(".").map(Number)); process.exit(Math.sign(a[0]-b[0]||a[1]-b[1]||a[2]-b[2])>0?0:1)' "$installed" "$version"; then
        echo "$pkg 本地 $installed 高于源版本 $version，跳过降级"
        return 0
    fi
    echo "安装 $pkg@$version（单次请求超时 120s）"
    ( while sleep 10; do echo "  $pkg 仍在安装，已用 $((SECONDS-start))s" >&2; done ) &
    timer=$!
    npm install -g --include=optional --fetch-timeout=120000 --loglevel=http "$pkg@$version" || result=$?
    kill "$timer" 2>/dev/null || :
    wait "$timer" 2>/dev/null || :
    (( result == 0 )) || return 1
    # npm may exit successfully even when a platform-specific binary failed.
    installed=$("$path" --version 2>/dev/null) || return 1
    [[ $installed == *" $version" || $installed == "$version (Claude Code)" ]]
}
ensure_npm() {
    try_routes "$package_routes" "$1" npm_package "$1" "$2"
    hash -r
    [[ $(command -v "$2") == "$NVM_BIN/$2" ]] || die "$2 路径异常，请检查 npm prefix"
    "$NVM_BIN/$2" --version
}
log "检查 npm 工具"
ensure_npm @openai/codex codex
ensure_npm @loongphy/codex-auth codex-auth

ensure_npm @fikrilal/agy-auth agy-auth
ensure_npm @anthropic-ai/claude-code claude

# Same platform manifest and SHA-512 as Google's Antigravity CLI installer.
# Stage the binary separately so an interrupted update preserves the old one.
install_agy() {
    local os arch base version url checksum current stage
    case $(uname -s) in Darwin) os=darwin ;; Linux) os=linux ;; esac
    case $(uname -m) in x86_64) arch=amd64 ;; *) arch=arm64 ;; esac
    base=https://antigravity-cli-auto-updater-974169037036.us-central1.run.app
    curl -fsSL "$base/manifests/${os}_$arch.json" -o "$work/agy.json" || return 1
    version=$(node -p 'require(process.argv[1]).version' "$work/agy.json") || return 1
    url=$(node -p 'require(process.argv[1]).url' "$work/agy.json") || return 1
    checksum=$(node -p 'require(process.argv[1]).sha512' "$work/agy.json") || return 1
    [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $checksum =~ ^[0-9a-f]{128}$ &&
       $url == https://storage.googleapis.com/antigravity-public/* ]] || return 1
    current=$("$HOME/.local/bin/agy" --version 2>/dev/null) || current=
    if [[ $current == "$version" ]]; then
        echo "agy $version 已安装"
        return 0
    fi
    echo "下载 agy $version"
    curl -fLS --progress-bar "$url" -o "$work/agy.payload" || return 1
    if command -v sha512sum >/dev/null; then
        printf '%s  %s\n' "$checksum" "$work/agy.payload" | sha512sum -c - || return 1
    else
        printf '%s  %s\n' "$checksum" "$work/agy.payload" | shasum -a 512 -c - || return 1
    fi
    case $url in
        *.tar.gz) tar -xOzf "$work/agy.payload" antigravity > "$work/agy" || return 1 ;;
        *) mv "$work/agy.payload" "$work/agy" || return 1 ;;
    esac
    chmod 755 "$work/agy" || return 1
    [[ $("$work/agy" --version) == "$version" ]] || return 1
    mkdir -p "$HOME/.local/bin" || return 1
    stage=$(mktemp "$HOME/.local/bin/.agy.XXXXXXXX") || return 1
    if ! install -m 755 "$work/agy" "$stage" || ! mv -f "$stage" "$HOME/.local/bin/agy"; then
        rm -f "$stage"
        return 1
    fi
}
google_routes=$github_routes
if [[ ${CODEX_GITHUB:-auto} == proxy && ${CODEX_NETWORK:-auto} != proxy ]]; then
    google_routes="direct $google_routes"
fi
try_routes "$google_routes" "Google Antigravity CLI" install_agy
"$HOME/.local/bin/agy" --version
for cli in "$HOME/.local/bin/agy" "$NVM_BIN/claude"; do
    "$cli" --help 2>&1 | grep -F -- --dangerously-skip-permissions >/dev/null || die "$cli 缺少 YOLO 参数"
done

log "检查 codexresume"
state=$HOME/.local/share/codex-setup
mkdir -p "$state"
setup_resume() {
    local tag
    tag=$(latest norbertm2050/codexresume-bin) || return 1
    export CODEXRESUME_INSTALL_DIR="$HOME/.local/bin"
    resume=$CODEXRESUME_INSTALL_DIR/codexresume
    fingerprint() {
        echo "$tag"
        if command -v sha256sum >/dev/null; then sha256sum "$resume"; else shasum -a 256 "$resume"; fi
    }
    if [[ ! -x $resume || ! -s $HOME/.local/share/codexresume/shell-init.sh ||
          $(cat "$state/release" 2>/dev/null) != "$(fingerprint 2>/dev/null)" ]] ||
          ! "$resume" --version >/dev/null 2>&1; then
        fetch https://raw.githubusercontent.com/norbertm2050/codexresume-bin/main/install.sh -o "$work/resume" || return 1
        try_routes "$github_routes" "codexresume-bin $tag 预编译包" env CODEXRESUME_NO_SHELL_SETUP=0 sh "$work/resume" "$tag" || return 1
        fingerprint > "$state/release" || return 1
    fi
    "$resume" --version || return 1
    echo "release $tag"
}
resume_failed=0
if ! setup_resume; then
    resume_failed=1
    echo "codexresume 安装或检查失败，继续配置 Codex。" >&2
fi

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
        cat <<'YOLO'
alias agy='agy --dangerously-skip-permissions'
if [ -f /.dockerenv ] || [ -f /run/.containerenv ] || [ -n "${KUBERNETES_SERVICE_HOST:-}${container:-}" ]; then
    alias claude='IS_SANDBOX=1 claude --dangerously-skip-permissions'
else
    alias claude='claude --dangerously-skip-permissions'
fi
YOLO
    else
        echo 'case "$(alias codex 2>/dev/null)" in *--dangerously-bypass-approvals-and-sandbox*) unalias codex ;; esac'
        for cli in agy claude; do
            echo "case \"\$(alias $cli 2>/dev/null)\" in *--dangerously-skip-permissions*) unalias $cli ;; esac"
        done
    fi
} > "$state/init.sh.tmp"
mv "$state/init.sh.tmp" "$state/init.sh"
# Only the explicit post-install step switches an already running shell.
# Keep startup hooks compatible with project-specific Node selections.
{
    printf 'export NVM_DIR=%q\n' "$NVM_DIR"
    printf '. "$NVM_DIR/nvm.sh" --no-use || return 1\n'
    printf 'nvm use --silent %q || return 1\n' "$lts"
    cat <<'ACTIVATE'
. "$HOME/.local/share/codex-setup/init.sh" || return 1
if [ -r "$HOME/.local/share/codexresume/shell-init.sh" ]; then
    . "$HOME/.local/share/codexresume/shell-init.sh" || return 1
fi
hash -r
if [ "$(command -v claude)" != "$NVM_BIN/claude" ] && [ "$(command claude --version)" != "$("$NVM_BIN/claude" --version)" ]; then
    export PATH="$NVM_BIN:$PATH"
    hash -r
fi
if [ "$(command -v node)" != "$NVM_BIN/node" ] ||
   [ "$(command codex --version)" != "$("$NVM_BIN/codex" --version)" ]; then
    export PATH="$NVM_BIN:$PATH"
    hash -r
fi
ACTIVATE
    printf 'if [ "$(codex --version)" != %q ]; then\n' "$("$NVM_BIN/codex" --version)"
    cat <<'ACTIVATE'
    echo '当前终端的 Codex 版本不匹配，请检查以下命令来源。' >&2
    type -a codex >&2
    return 1
fi
[ "$(agy --version)" = "$("$HOME/.local/bin/agy" --version)" ] &&
    [ "$(agy-auth --version)" = "$("$NVM_BIN/agy-auth" --version)" ] &&
    [ "$(claude --version)" = "$("$NVM_BIN/claude" --version)" ] || {
        echo '工具版本不匹配，请检查以下命令来源。' >&2
        type -a agy agy-auth claude >&2
        return 1
    }
printf '当前终端已生效：%s，Node.js %s\n' "$(codex --version)" "$(node -v)"
ACTIVATE
} > "$state/activate.sh.tmp"
bash -n "$state/activate.sh.tmp"
if command -v zsh >/dev/null; then zsh -fn "$state/activate.sh.tmp"; fi
mv "$state/activate.sh.tmp" "$state/activate.sh"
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
    echo "注意：交互式 codex、agy、claude 已开启 YOLO。可在命令前加 command 临时绕过别名。"
fi
if (( resume_failed )); then
    die "Codex 和 codex-auth 已完成配置，codexresume 未通过检查。请在网络恢复后重跑。"
fi
echo '安装检查通过。单独运行安装脚本时，可执行 . "$HOME/.local/share/codex-setup/activate.sh"'
