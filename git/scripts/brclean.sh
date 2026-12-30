#!/bin/bash
# git brclean [-n] [-y] [-f] - fetch, then delete the branches that git brls lists
# as local only, landed or not. Shows the list and asks once.
#   -n, --dry-run  only show the list
#   -y, --yes      do not ask
#   -f, --force    accepted like in the other scripts, but changes nothing here
# Branches that are checked out in a worktree are kept (see git wtclean), and so
# are main, master, dev and develop. For a branch with commits that are nowhere
# else, the list has the command that restores it.

. "${0%/*}/private/lib.sh"
parse_args nyf "$@"
[ ${#ARGS[@]} -eq 0 ] || die 'brclean takes no branch names'
init_worktrees
fetch
load_targets HEAD

while IFS=$TAB read -r kind b; do
    [ "$kind" = local ] || continue
    if worktree_of "$b"; then plan_keep "$b" "checked out in ${WT_PATH[REPLY]}"; continue; fi
    sha=$(git rev-parse "refs/heads/$b") note=
    if ! landed "$sha"; then unlanded_note "$b" "$sha"; note=$REPLY; fi
    plan_drop "$b" "$sha" -1 "$note"
done < <(branch_kinds)

plan_ask_and_run
