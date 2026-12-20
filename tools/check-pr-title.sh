#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

title=${PR_TITLE-${1-}}
types='feat|fix|perf|docs|refactor|test|build|ci|chore|style|revert'
pattern="^($types)"'(\([a-z0-9._/-]+\))?!?: [^[:space:]].*$'

if [[ $title =~ $pattern && $title != *[$'\r\n']* ]]; then
    exit 0
fi

printf 'Invalid PR title: "%s"\n' "${title//[$'\r\n']/ }" >&2
echo 'Use <type>(<scope>): <subject> or <type>: <subject> on one line. Add ! before : for breaking changes.' >&2
echo "Allowed types: ${types//|/, }. Scope: a-z, 0-9, . _ / -" >&2
echo 'Release Please uses feat, fix, perf, docs and refactor to populate CHANGELOG.md.' >&2
exit 1
