#!/usr/bin/env bash
set -eo pipefail
die() { echo "$*" >&2; exit 1; }
# Load the actual functions without executing the installer.
eval "$(sed -n '/^direct()/,/^# BEGIN downloads/p' install.sh)"
unset CODEX_NETWORK
export https_proxy=http://test.invalid:8080 all_proxy=socks5://test.invalid:1080
curl() {
    [[ "$*" == *"--noproxy *"* ]] || return 1
    echo "loc=$region_code"
}
probe() {
    if [[ -n $https_proxy ]]; then
        [[ $npm_config_https_proxy == http://test.invalid:8080 ]] || exit 2
        echo proxy
        return 0
    fi
    [[ -z $all_proxy && $NO_PROXY == '*' ]] || exit 2
    case $npm_config_registry in
        https://registry.npmmirror.com) echo mirror ;;
        https://registry.npmjs.org) echo direct ;;
    esac
    return 1
}
region_code=CN
choose_routes
[[ $(try_routes "$package_routes" package probe) == $'mirror\ndirect\nproxy' ]]
[[ $(try_routes "$github_routes" github probe) == $'direct\nproxy' ]]
region_code=SG
choose_routes
[[ $(try_routes "$package_routes" package probe) == $'direct\nmirror\nproxy' ]]
[[ $https_proxy == http://test.invalid:8080 ]]
CODEX_NETWORK=proxy choose_routes
[[ $package_routes == proxy && $github_routes == proxy ]]
direct
region_code=unknown
choose_routes
[[ $package_routes == 'direct mirror' && $github_routes == direct ]]
