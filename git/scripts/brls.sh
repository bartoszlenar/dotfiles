#!/bin/sh
# git brls - fetch, then list the branches in three groups: Local (tracks a
# remote branch), Local only (tracks none, or one that is gone) and Remote only.

f() {
    c=never h= r=; [ -t 1 ] && c=always h='\033[38;5;183m' r='\033[0m'
    git fetch --all --prune --quiet || echo 'Fetch failed, showing cached info.' >&2
    w=$(git for-each-ref --format='%(refname:short)' refs/heads refs/remotes | awk '{ if (length($0) > m) m = length($0) } END { print m + 1 }')
    n='%(align:'$w')%(refname:short)%(end)%(color:reset) %(color:245)%(objectname:short)%(color:reset)'
    sec() { s=$(grep .); [ -z "$s" ] || printf "$h%s$r\n%s\n\n" "$1" "$s"; }
    git for-each-ref --color=$c --format='%(if)%(if:notequals=[gone])%(upstream:track)%(then)%(upstream)%(end)%(then)%(HEAD) %(color:151)'"$n"' %(color:111)[%(upstream:short)%(if)%(upstream:track)%(then): %(upstream:track,nobracket)%(end)]%(color:reset) %(contents:subject)%(end)' refs/heads | sec Local
    git for-each-ref --color=$c --format='%(if)%(if:notequals=[gone])%(upstream:track)%(then)%(upstream)%(end)%(then)%(else)%(HEAD) %(color:216)'"$n"' %(contents:subject)%(end)' refs/heads | sec 'Local only'
    { git for-each-ref --format='%(refname:short)%09%(upstream:lstrip=2)' refs/heads
      git for-each-ref --color=$c --format='%(if)%(symref)%(then)%(else)%(refname:lstrip=2)%09%(refname:lstrip=3)%09  %(color:216)'"$n"' %(contents:subject)%(end)' refs/remotes; } \
    | awk -F'\t' 'NF == 2 { k[$1]; k[$2]; next } NF > 2 && !($1 in k) && !($2 in k) { sub(/^[^\t]*\t[^\t]*\t/, ""); print }' | sec 'Remote only'
}

f "$@"
