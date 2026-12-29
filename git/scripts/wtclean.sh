#!/bin/sh
# git wtclean [agents] [--stale] [-n|--dry-run] [-f|--force] - remove the linked
# worktrees and their branches, except the one you are in and locked ones.
# Without agents the worktree-agent-* ones are left alone, with it only those are
# removed. --stale also takes worktrees whose lock is stale.

f() {
    unset GIT_DIR
    dry= force= agents= stale=
    for a in "$@"; do case $a in agents) agents=1;; -n|--dry-run) dry=1;; -f|--force) force=1;; --stale) stale=1;; *) echo 'Usage: git wtclean [agents] [--stale] [-n|--dry-run] [-f|--force]' >&2; return 1;; esac; done
    cur=$(git rev-parse --show-toplevel) || return 1
    t=$(printf '\t'); exec 3>&1
    list=$(git worktree list --porcelain \
    | awk 'function o() { if (i > 1) print p "\t" s "\t" b } /^worktree / { o(); i++; p = substr($0, 10); b = ""; s = "ok" } /^branch / { b = substr($0, 19) } /^locked/ { s = $0; gsub(/\t/, " ", s) } /^prunable/ { s = "gone" } END { o() }' \
    | while IFS=$t read -r p s b; do
        case $b in (worktree-agent-*) [ -n "$agents" ] || continue;; (*) [ -z "$agents" ] || continue;; esac
        [ "$(git -C "$p" rev-parse --show-toplevel 2>/dev/null)" != "$cur" ] || { printf 'Skipping %s (you are in it)\n' "$p" >&3; continue; }
        m=ok note=
        case $s in
            (locked*) s=${s#locked}; if note=$("$(dirname "$0")/private/wtlock.sh" "${s# }"); then m=stale; [ -n "$stale" ] || note="$note, use --stale to include"; fi
                if [ $m != stale ] || [ -z "$stale" ]; then printf 'Skipping %s (%s)\n' "$p" "$note" >&3; continue; fi;;
            (gone) [ -z "$agents" ] || { printf 'Would delete branch %s\n' "$b" >&3; printf '%s\t%s\t%s\n' - ok "$b"; }; continue;;
        esac
        printf 'Would remove %s [%s]\n' "$p" "${b:-detached HEAD}" >&3
        [ -z "$note" ] || printf '  %s\n' "$note" >&3
        [ -z "$(git -C "$p" status --porcelain 2>/dev/null)" ] || echo '  has uncommitted changes' >&3
        n=0; [ -z "$b" ] || n=$(git rev-list --count "HEAD..refs/heads/$b" 2>/dev/null)
        [ "${n:-0}" -eq 0 ] || printf '  %s commit(s) not in HEAD\n' "$n" >&3
        printf '%s\t%s\t%s\n' "$p" $m "$b"
    done
    [ -z "$agents" ] || git for-each-ref --format='%(if)%(worktreepath)%(then)%(else)%(refname:lstrip=2)%(end)' 'refs/heads/worktree-agent-*' \
    | while read -r b; do
        [ -n "$b" ] || continue
        printf 'Would delete branch %s\n' "$b" >&3; printf '%s\t%s\t%s\n' - ok "$b"
    done)
    [ -n "$list" ] || echo 'No worktrees to clean.'
    [ -z "$dry" ] || return 0
    if [ -n "$list" ] && [ -z "$force" ]; then printf 'Delete all of the above? [y/N] '; read -r a; case $a in y|Y) ;; *) return 0;; esac; fi
    git worktree prune
    [ -n "$list" ] || return 0
    printf '%s\n' "$list" | while IFS=$t read -r p m b; do
        ff=; [ $m != stale ] || ff=--force
        if [ "$p" != - ]; then git worktree remove --force $ff -- "$p" || continue; printf 'Removed %s\n' "$p"; fi
        [ -z "$b" ] || git branch -D -- "$b"
    done
}

f "$@"
