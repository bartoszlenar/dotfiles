#!/bin/bash
# git wtdrop [--only] [-n] [-y] [-f] <source> - delete a worktree and its branch,
# landed or not, with all the ticket worktrees that were made for it and merged
# into it. Shows the list and asks once.
#   <source>       a branch, or the path or folder name of a worktree
#   --only         leave the ticket worktrees alone
#   -n, --dry-run  only show the list
#   -y, --yes      do not ask
#   -f, --force    also when there are uncommitted changes or a live lock
# Tickets with commits that were never merged into <source> are kept. For a
# <source> that has not landed, the list has the command that restores it.

. "${0%/*}/private/lib.sh"
parse_args nyfo "$@"
[ ${#ARGS[@]} -eq 1 ] || die 'usage: git wtdrop [--only] [-n] [-y] [-f] <source>'
init_worktrees
find_source "${ARGS[0]}"
load_targets HEAD

! never "$SRC_BRANCH" "$SRC_WT" || die "cannot drop $SRC_NAME: $REPLY"
inspect "$SRC_WT"
[ -z "$BLOCK" ] || [ -n "$FORCE" ] || die "not dropping $SRC_NAME: $BLOCK (use -f)"

note=
if ! landed "$SRC_SHA"; then unlanded_note "$SRC_BRANCH" "$SRC_SHA"; note=$REPLY; fi
plan_family "$note"
plan_ask_and_run
