#!/bin/bash
# git wtland [-m <message>] [-n] [-y] [-f] <source> - squash <source> into the
# branch you are on as one commit, then delete <source> and its ticket worktrees
# like git wtdrop does. Shows what it will do and asks once.
#   <source>       a branch, or the path or folder name of a worktree
#   -m, --message  the commit message, without it your editor opens
#   -n, --dry-run  only show what would happen
#   -y, --yes      do not ask, needs -m
#   -f, --force    also when <source> has uncommitted changes (these are lost, not
#                  landed) or a live lock
# When anything is in the way, conflicts too, it stops before changing anything.

. "${0%/*}/private/lib.sh"
parse_args nyfm "$@"
[ ${#ARGS[@]} -eq 1 ] || die 'usage: git wtland [-m <message>] [-n] [-y] [-f] <source>'
[ -z "$YES" ] || [ -n "$MSG" ] || [ -n "$DRY" ] || die '-y needs a message: add -m "..."'
init_worktrees
find_source "${ARGS[0]}"
load_targets HEAD

[ -n "$CURRENT_BRANCH" ] || die 'you are not on a branch'
[ -n "$SRC_BRANCH" ] || die "$SRC_NAME is not on a branch"
! never "$SRC_BRANCH" "$SRC_WT" || die "cannot land $SRC_BRANCH: $REPLY"
files=$(changed_files "$CURRENT") || die 'cannot check for changes here'
[ -z "$files" ] || die "$CURRENT_BRANCH has uncommitted changes, commit them first:$NL$files"
inspect "$SRC_WT"
[ -z "$BLOCK" ] || [ -n "$FORCE" ] || die "not landing $SRC_BRANCH: $BLOCK (use -f)"

# the merge without touching any file, to know that it will work
head=$(git rev-parse HEAD)
merged=$(git merge-tree --write-tree --name-only --no-messages "$head" "$SRC_SHA")
case $? in
    0) ;;
    1) die "$SRC_BRANCH conflicts with $CURRENT_BRANCH, merge $CURRENT_BRANCH into it first. Files:$NL$(printf '%s\n' "$merged" | sed 1d)" ;;
    *) die "cannot merge $SRC_BRANCH" ;;
esac
[ "$merged" != "$(git rev-parse 'HEAD^{tree}')" ] ||
    die "nothing to land, $CURRENT_BRANCH already has all of $SRC_BRANCH (git wtdrop $SRC_BRANCH deletes it)"

printf 'Squash %s into %s (%s commit(s))\n' "$C_BRANCH$SRC_BRANCH$C_OFF" "$C_BRANCH$CURRENT_BRANCH$C_OFF" "$(git rev-list --count "$head..$SRC_SHA")"
plan_family
plan_settle
plan_print
[ -z "$DRY" ] || exit 0
confirm 'Continue?' || exit 1

if [ -z "$MSG" ]; then
    file=$(git rev-parse --git-path COMMIT_EDITMSG)
    {
        echo
        {
            echo "Squashing $SRC_BRANCH into $CURRENT_BRANCH:"
            git log --reverse --no-merges --format='  %s' "$head..$SRC_SHA"
            echo 'An empty message cancels.'
        } | git stripspace --comment-lines
    } >"$file"
    sh -c "$(git var GIT_EDITOR) \"\$1\"" editor "$file" || die 'the editor failed, nothing changed'
    MSG=$(git stripspace --strip-comments <"$file")
    [ -n "$MSG" ] || { echo 'Empty message, nothing changed.'; exit 1; }
    [ "$(git rev-parse HEAD)" = "$head" ] && [ -z "$(changed_files "$CURRENT")" ] ||
        die "$CURRENT_BRANCH changed meanwhile, nothing landed"
fi

# --ff because merge.ff=only would refuse the squash
if ! git merge --squash --ff --quiet "$SRC_SHA" >/dev/null || ! git commit --quiet -m "$MSG"; then
    git reset --quiet --merge
    die "could not commit, $CURRENT_BRANCH is as it was"
fi
git --no-pager log -1 --format="Landed %h %s"
plan_run
