#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
unset PR_TITLE

bash tools/check-pr-title.sh 'ci: enforce conventional commit PR titles'
for title in \
    'feat(terminal): show the last reply' \
    'fix: restore focus' \
    'perf(ui.v2/grid_cache): reuse cells' \
    'docs: explain setup' \
    'refactor: split the parser' \
    'test: cover empty input' \
    'style: align labels' \
    'revert: undo the layout change' \
    'chore(main): release 0.1.1' \
    'build(deps): bump bun from 1.4.4 to 1.4.5' \
    'build(deps-dev): bump foo' \
    'feat!: drop old format' \
    'fix(api)!: change shape'; do
    PR_TITLE="$title" bash tools/check-pr-title.sh
done

for title in \
    'Restore focus' \
    'Build(deps): bump bun' \
    'update: bump bun' \
    'fix(): restore focus' \
    'fix(UI): restore focus' \
    'fix(two words): restore focus' \
    'fix:restore focus' \
    'fix: ' \
    $'fix:  \t' \
    $'fix: restore focus\nsecond line' \
    $'fix: restore focus\rsecond line'; do
    if PR_TITLE="$title" bash tools/check-pr-title.sh 2>/dev/null; then
        printf 'Accepted invalid PR title: %q\n' "$title" >&2
        exit 1
    fi
done
