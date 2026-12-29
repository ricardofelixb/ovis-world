#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."

retired=(companion/src/ovis companion/src/ipc/card.ts companion/test/fake-ovis companion/test/ovis
    companion/test/verify-ovis.ts companion/vendor/ovis tools/fetch-ovis.sh tools/install-ovis.sh
    tools/pins/ovis.lock tools/tests/ovis-pin.sh tools/observe.ts tools/ovis-probe.sh)
for path in "${retired[@]}"; do
    if [[ -e $path || -L $path ]]; then echo "Retired backend path: $path" >&2; exit 1; fi
done

# Check shipping paths and setup guides, not historical specs, rejection fixtures or legal notices.
pattern='@ovis/|vendor/ovis([^[:alnum:]_-]|$)|fetch-ovis|install-ovis|ovis-(pin|probe)\.sh|verify-ovis|ovis\.lock|OVIS_(SRC|TOKEN|DEVICE_TOKEN|VENDOR_STAGE)|ovis (add|status|sdk)([[:space:]`]|$)|Ovis (SDK|host|server)|desk\.preview\.changed|review_requested|review_threads|next_agent_key'
paths=(companion/src companion/{package.json,bun.lock,bunfig.toml,tsconfig.json}
    tools/{package-*.sh,check.sh,integration.sh,tests/package-linux.sh}
    .github/{workflows,ISSUE_TEMPLATE} packaging game/{core,platform,xr} contracts/ipc/v1
    README.md CONTRIBUTING.md SECURITY.md docs/{live-desk.md,vr-session.md,adr})
if grep -rEnI --exclude='*.uid' --exclude='*.svg' "$pattern" "${paths[@]}"; then
    echo 'Found a retired backend reference in an active path' >&2
    exit 1
else
    status=$?
    [[ $status == 1 ]] || exit "$status"
fi

engine=companion/vendor/ghostty-wasm
[[ $(od -An -N8 -tx1 "$engine/ghostty-vt.wasm" | tr -d '[:space:]') == 0061736d01000000 ]]
for notice in "$engine"/LICENSE.{ghostty,ovis}; do
    grep -Fq 'Permission is hereby granted, free of charge' "$notice"
done
for package in linux macos windows; do
    grep -Fq 'package_version ' "tools/package-$package.sh"
done
grep -Fq 'THIRD_PARTY_NOTICES.txt' tools/package-common.sh
grep -Fq 'THIRD_PARTY_NOTICES.txt' packaging/linux/install.sh
