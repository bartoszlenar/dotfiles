#!/bin/sh
# git brclean [-n|--dry-run] [-f|--force] - fetch, then delete the local branches
# that track no remote branch, or one that is gone. Branches checked out in a
# worktree are skipped.

f() {
    dry= force=
    for a in "$@"; do case $a in -n|--dry-run) dry=1;; -f|--force) force=1;; *) echo 'Usage: git brclean [-n|--dry-run] [-f|--force]' >&2; return 1;; esac; done
    git fetch --all --prune --quiet || echo 'Fetch failed, using cached info.' >&2
    t=$(printf '\t'); exec 3>&1
    list=$(git for-each-ref --format='%(if)%(if:notequals=[gone])%(upstream:track)%(then)%(upstream)%(end)%(then)%(else)%(refname:lstrip=2)%09%(worktreepath)%(end)' refs/heads \
    | while IFS=$t read -r b p; do
        [ -n "$b" ] || continue
        [ -z "$p" ] || { printf 'Skipping %s (checked out in %s)\n' "$b" "$p" >&3; continue; }
        git for-each-ref --format='Would delete %(color:216)%(refname:lstrip=2)%(color:reset) %(color:245)%(objectname:short)%(color:reset) %(contents:subject) %(color:151)(%(committerdate:relative))%(color:reset)' "refs/heads/$b" >&3
        n=$(git rev-list --count "HEAD..refs/heads/$b" 2>/dev/null)
        [ "${n:-0}" -eq 0 ] || printf '  %s commit(s) not in HEAD\n' "$n" >&3
        printf '%s\n' "$b"
    done)
    [ -n "$list" ] || { echo 'No branches to clean.'; return 0; }
    [ -z "$dry" ] || return 0
    if [ -z "$force" ]; then printf 'Delete all of the above? [y/N] '; read -r a; case $a in y|Y) ;; *) return 0;; esac; fi
    printf '%s\n' "$list" | while read -r b; do git branch -D -- "$b"; done
}

f "$@"
