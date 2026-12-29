#!/bin/sh
# git wtls - list the worktrees with the date of their last commit and, for a
# locked one, what holds the lock.

f() {
    t=$(printf '\t')
    git worktree list --verbose \
    | awk '/^\t/ { l = l $0; next } NR > 1 { print l } { l = $0 } END { print l }' \
    | while IFS= read -r l; do
        note=; case $l in *"$t"*) note=${l#*"$t"}; l=${l%%"$t"*};; esac
        case $note in 'locked: '*) note=$("$(dirname "$0")/private/wtlock.sh" "${note#locked: }");; esac
        h=$(printf '%s' "$l" | sed -E 's/.* ([0-9a-f]{7,64}) +[[(].*/\1/')
        printf '%-16s  %s\n' "$(git --no-pager log -1 --date='format:%Y-%m-%d %H:%M' --format=%cd "$h" -- 2>/dev/null)" "$l${note:+ $note}"
    done
}

f "$@"
