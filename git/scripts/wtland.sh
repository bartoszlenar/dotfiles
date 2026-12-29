#!/bin/sh
# git wtland <branch> [message] - squash <branch> into the current branch as one
# commit, then drop it with wtdrop --all.

f() {
    [ -n "$1" ] || { echo 'Usage: git wtland <branch> [message]' >&2; return 1; }
    git symbolic-ref -q HEAD >/dev/null || { echo 'Detached HEAD' >&2; return 1; }
    git show-ref --verify --quiet "refs/heads/$1" || { echo 'Local branch not found' >&2; return 1; }
    status=$(git status --porcelain) || return 1
    [ -z "$status" ] || { echo 'Destination worktree is dirty' >&2; return 1; }
    tip=$(git rev-parse "refs/heads/$1") || return 1
    git merge --squash "$tip" && git commit -m "${2:-$1}" || return 1
    "$(dirname "$0")/wtdrop.sh" --all "$1" "$tip"
}

f "$@"
