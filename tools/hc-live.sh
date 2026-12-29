#!/usr/bin/env bash
# Run a live test without touching the user's herdr-core session.
set -euo pipefail
cd "$(dirname "$0")/.."
cases=(connect rooms watch type preview hire image talk files pulls)
case ${1:-} in
    all)
        [[ $# == 1 ]] || exit 2
        for scenario in "${cases[@]}"; do "$0" "$scenario"; done
        exit
        ;;
    *)
        if [[ $# != 1 || " ${cases[*]} " != *" $1 "* ]]; then
            echo 'Usage: tools/hc-live.sh {all|connect|rooms|watch|type|preview|hire|image|talk|files|pulls}' >&2
            exit 2
        fi
        ;;
esac
bun=$(bun -e 'console.log(process.execPath)')
root=$(mktemp -d /tmp/ovis-hc.XXXXXXXX)
started=false
cleanup() {
    local status=$?
    if $started; then
        if ! hc server stop >/dev/null; then
            echo 'Could not stop the scratch herdr-core' >&2
            if (( status == 0 )); then status=1; fi
        fi
    fi
    rm -rf -- "$root"
    return "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
unset HC_SOCKET HC_TERMINAL_ID
export HC_SESSION=${root##*/} OVIS_HC_LIVE_ROOT=$root
export XDG_RUNTIME_DIR="$root/run" XDG_STATE_HOME="$root/state" XDG_CONFIG_HOME="$root/config"
mkdir -m 700 "$XDG_RUNTIME_DIR" "$XDG_STATE_HOME" "$XDG_CONFIG_HOME" "$root/home" "$root/bin"
export HOME="$root/home" PATH="$root/bin:$PATH"
if [[ $1 == pulls ]]; then
    install -m 700 companion/test/hc/fixtures/gh "$root/bin/gh"
    export GH_CONFIG_DIR="$root/gh-config"
    unset GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN
fi
started=true
hc server start >/dev/null
"$bun" test --cwd companion test/hc/live.test.ts -t "^$1:"
