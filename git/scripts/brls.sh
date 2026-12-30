#!/bin/bash
# git brls - fetch, then list the branches in three groups:
#   Mixed        local, and on a remote (tracked, or a branch with the same name)
#   Local only   on no remote, or its remote branch was deleted
#   Remote only  no local branch for it
# * is the current branch, + is checked out in another worktree.

. "${0%/*}/private/lib.sh"
parse_args '' "$@"
[ ${#ARGS[@]} -eq 0 ] || die 'brls takes no arguments'
fetch

color=never; [ -z "$C_OFF" ] || color=always
kinds=$(branch_kinds)
width=$(git for-each-ref --format='%(refname:short)' refs/heads refs/remotes | awk '{ if (length > m) m = length } END { print m + 1 }')
name="%(align:$width)%(refname:short)%(end)%(color:reset) %(color:245)%(objectname:short)%(color:reset)"

section() { # <title>, prints the lines on stdin below it, nothing when there are none
    local lines
    lines=$(cat)
    [ -z "$lines" ] || printf '%s\n%s\n\n' "$C_HEAD$1$C_OFF" "$lines"
}
local_branches() { # <kind> <color>
    git for-each-ref --color=$color --format="%(refname:lstrip=2)%09%(if)%(HEAD)%(then)%(HEAD)%(else)%(if)%(worktreepath)%(then)+%(else) %(end)%(end) %(color:$2)$name%(if)%(upstream)%(then) %(color:111)[%(upstream:short)%(if)%(upstream:track)%(then): %(upstream:track,nobracket)%(end)]%(color:reset)%(end) %(contents:subject)" refs/heads |
        kinds=$kinds kind=$1 awk '
            BEGIN { n = split(ENVIRON["kinds"], l, "\n"); while (n) { split(l[n--], f, "\t"); k[f[2]] = f[1] } }
            { b = $0; sub(/\t.*/, "", b); sub(/^[^\t]*\t/, "") } k[b] == ENVIRON["kind"]'
}

local_branches mixed 151 | section Mixed
local_branches local 216 | section 'Local only'
{
    git for-each-ref --format='%(refname:lstrip=2)%09%(upstream:lstrip=2)' refs/heads
    git for-each-ref --color=$color --format="%(if)%(symref)%(then)%(else)%(refname:lstrip=2)%09%(refname:lstrip=3)%09  %(color:216)$name %(contents:subject)%(end)" refs/remotes
} | awk -F'\t' 'NF == 2 { k[$1]; k[$2]; next } NF > 2 && !($1 in k) && !($2 in k) { sub(/^[^\t]*\t[^\t]*\t/, ""); print }' | section 'Remote only'
