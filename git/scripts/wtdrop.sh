#!/bin/sh
# git wtdrop [--all] <branch> - delete a branch and its worktree.
# --all: also drops every branch merged into <branch>, and keeps anything with
# unsaved work or a running session.

lock() {
    git worktree list --porcelain | p="$1" awk '/^worktree / { m = substr($0, 10) == ENVIRON["p"] } m && /^locked/ { print }'
}
keep() {
    case $1 in main|master|dev|develop) echo 'long-lived branch'; return;; esac
    [ "$(git rev-parse -q --verify "refs/heads/$1")" = "$2" ] || { echo 'has new commits'; return; }
    [ -n "$3" ] || return 0
    [ ! -d "$3/.git" ] || { echo 'checked out in the main worktree'; return; }
    l=$(lock "$3"); l=${l#locked}
    [ -z "$(lock "$3")" ] || n=$("$(dirname "$0")/private/wtlock.sh" "${l# }") || { echo "$n"; return; }
    [ -d "$3" ] || return 0
    d=$(git -C "$3" status --porcelain --untracked-files=normal 2>/dev/null) || { echo 'cannot check for changes'; return; }
    [ -z "$d" ] || echo 'has uncommitted changes'
}
all() {
    t=$(printf '\t'); exec 3>&1
    tip=${2:-$(git rev-parse "refs/heads/$1")}
    [ "$(git rev-parse "refs/heads/$1")" = "$tip" ] || printf 'Keeping %s (has new commits)\n' "$1"
    [ "$(git merge-tree --write-tree HEAD "$tip" 2>/dev/null)" = "$(git rev-parse 'HEAD^{tree}')" ] || printf 'Warning: HEAD does not have all changes from %s, was it landed?\n' "$1"
    list=$(git for-each-ref --merged="$tip" --no-merged=HEAD --format='%(refname:lstrip=2)%09%(objectname)%09%(worktreepath)' refs/heads \
    | while IFS=$t read -r b s p; do
        why=$(keep "$b" "$s" "$p")
        [ -z "$why" ] || { printf 'Keeping %s (%s)\n' "$b" "$why" >&3; continue; }
        printf 'Would drop %s [%s]\n' "${p:-no worktree}" "$b" >&3
        i=; [ -z "$p" ] || i=$(git -C "$p" status --porcelain --ignored 2>/dev/null | sed -n 's/^!! //p' | paste -sd ' ' -)
        [ -z "$i" ] || printf '  also deletes ignored files: %s\n' "$i" >&3
        printf '%s\t%s\t%s\n' "$b" "$s" "$p"
    done)
    [ -n "$list" ] || { echo 'Nothing to drop.'; return 0; }
    printf 'Drop these %s branch(es) and their worktrees? [y/N] ' $(printf '%s\n' "$list" | grep -c .); read -r a
    case $a in y|Y) ;; *) return 0;; esac
    printf '%s\n' "$list" | while IFS=$t read -r b s p; do
        why=$(keep "$b" "$s" "$p")
        [ -z "$why" ] || { printf 'Keeping %s (%s)\n' "$b" "$why"; continue; }
        if [ -n "$p" ]; then
            [ -z "$(lock "$p")" ] || git worktree unlock "$p"
            git worktree remove -- "$p" || continue; printf 'Removed %s\n' "$p"
        fi
        git branch -D -- "$b"
    done
}
f() {
    unset GIT_DIR
    all=; [ "$1" != --all ] || { all=1; shift; }
    [ -n "$1" ] || { echo 'Usage: git wtdrop [--all] <branch>' >&2; return 1; }
    git show-ref --verify --quiet "refs/heads/$1" || { echo 'Local branch not found' >&2; return 1; }
    [ "$(git symbolic-ref -q HEAD)" != "refs/heads/$1" ] || { echo 'Cannot drop current branch' >&2; return 1; }
    [ -z "$all" ] || { all "$1" "$2"; return; }
    wt=$(git for-each-ref --format='%(worktreepath)' "refs/heads/$1") || return 1
    ff= l=; [ -z "$wt" ] || l=$(lock "$wt")
    printf '%s [%s]\n' "${wt:-no worktree}" "$1"
    if [ -n "$l" ]; then
        l=${l#locked}; n=$("$(dirname "$0")/private/wtlock.sh" "${l# }") && ff=--force; printf '  %s\n' "$n"
        [ -n "$ff" ] || { echo '  Not dropping a locked worktree' >&2; return 1; }
    fi
    [ -z "$wt" ] || [ -z "$(git -C "$wt" status --porcelain 2>/dev/null)" ] || echo '  has uncommitted changes'
    n=$(git rev-list --count "HEAD..refs/heads/$1" 2>/dev/null)
    [ "${n:-0}" -eq 0 ] || printf '  %s commit(s) not in HEAD\n' "$n"
    printf '  Delete? [y/N] '; read a
    case $a in y|Y) ;; *) return 0;; esac
    if [ -n "$wt" ]; then git worktree remove --force $ff -- "$wt" || return 1; printf 'Removed %s\n' "$wt"; fi
    git branch -D -- "$1"
}

f "$@"
