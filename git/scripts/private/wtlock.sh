#!/bin/sh
# wtlock.sh <lock reason> - helper for wtls, wtdrop and wtclean: describes a
# worktree lock from its reason, exits 0 only if it is stale.

f() {
    pid=$(printf '%s' "$1" | sed -n 's/^claude .*(pid \([0-9][0-9]*\).*/\1/p')
    [ -n "$pid" ] || { printf 'locked%s\n' "${1:+: $1}"; return 1; }
    ps -p 1 >/dev/null 2>&1 || { printf 'locked, cannot check pid %s\n' "$pid"; return 1; }
    now=$(LC_ALL=C ps -p "$pid" -o lstart= | xargs)
    [ -n "$now" ] || { printf 'locked, stale: pid %s is gone\n' "$pid"; return 0; }
    was=$(printf '%s' "$1" | sed -n 's/.* start \(.*\))$/\1/p' | xargs)
    if [ -z "$was" ] || [ "$was" = "$now" ]; then echo 'locked, session running'
    else printf 'locked, pid %s runs but has another start time\n' "$pid"; fi
    return 1
}

f "$@"
