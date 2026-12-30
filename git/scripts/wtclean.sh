#!/bin/bash
# git wtclean [-n] [-y] [-f] - remove the finished worktrees and their branches:
# the ones whose work has landed in the current or a long-lived branch, or that
# have no commits of their own. Shows the list and asks once.
#   -n, --dry-run  only show the list
#   -y, --yes      do not ask
#   -f, --force    also finished ones with uncommitted changes or a live lock
# A lock that a dead Claude session left behind does not count. To remove a
# worktree that is not finished, use git wtdrop.

. "${0%/*}/private/lib.sh"
parse_args nyf "$@"
[ ${#ARGS[@]} -eq 0 ] || die 'wtclean takes no names, use git wtdrop <name> for a single worktree'
init_worktrees
load_targets HEAD

for ((i = 1; i < ${#WT_PATH[@]}; i++)); do
    b=${WT_BRANCH[i]} sha=${WT_SHA[i]}
    if never "$b" "$i" || landed "$sha"; then
        plan_drop "$b" "$sha" "$i"
    else
        plan_keep "${b:-${WT_PATH[i]}}" "$(git rev-list --count "$sha" --not "${TARGET_SHA[@]}") commit(s) not landed"
    fi
done

plan_ask_and_run
