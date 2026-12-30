#!/bin/bash
# git wtls - list the worktrees: branch, date of the last commit, state and path.
# Ticket worktrees are below the worktree that they were most likely made for: the
# older one that they share the most unlanded commits with. That is a guess, and
# nothing is ever deleted because of it. * is the worktree you are in.

. "${0%/*}/private/lib.sh"
parse_args '' "$@"
[ ${#ARGS[@]} -eq 0 ] || die 'wtls takes no arguments'
init_worktrees
load_targets

# PARENT[i] is the number of the root worktree, or -1. OWN[i] is how many commits
# have not landed, MISSING[i] how many of those the root does not have.
PARENT=() OWN=() MISSING=()
while read -r i p own missing; do PARENT[i]=$p OWN[i]=$own MISSING[i]=$missing; done < <(
    for i in "${!WT_PATH[@]}"; do
        born "${WT_BRANCH[i]}"
        echo "born $i $REPLY"
        [ -z "${WT_SHA[i]}" ] || git rev-list "${WT_SHA[i]}" --not "${TARGET_SHA[@]}" | sed "s/^/$i /"
    done | awk '
        $1 == "born" { n = $2 + 1; born[$2] = $3; next }
        { own[$1]++; for (j = 0; j < $1; j++) if ((j, $2) in has) { shared[j, $1]++; shared[$1, j]++ } has[$1, $2] }
        function older(a, b) { return born[a] < born[b] || (born[a] == born[b] && a < b) }
        END {
            for (i = 0; i < n; i++) {
                p = -1
                if (born[i]) for (j = 0; j < n; j++)
                    if (j != i && shared[i, j] && older(j, i) && (p < 0 || shared[i, j] > shared[i, p] || (shared[i, j] == shared[i, p] && older(j, p)))) p = j
                print i, p, own[i] + 0, own[i] - (p < 0 ? 0 : shared[i, p])
            }
        }')

state() { # <number>
    local s=
    if [ "${PARENT[$1]}" -ge 0 ]; then
        if [ "${MISSING[$1]}" = 0 ]; then s='merged into root'; else s="${MISSING[$1]} not in root"; fi
    elif [ -n "${WT_BRANCH[$1]}" ] && is_long_lived "${WT_BRANCH[$1]}"; then :
    elif [ "${OWN[$1]}" = 0 ]; then s='landed'
    elif landed "${WT_SHA[$1]}"; then s='landed'
    else s="${OWN[$1]} ahead"
    fi
    [ "$1" != 0 ] || s="main checkout${s:+ · $s}"
    if [ -n "${WT_LOCKED[$1]}" ]; then check_lock "${WT_REASON[$1]}"; s="${s:+$s · }$REPLY"; fi
    if [ ! -d "${WT_PATH[$1]}" ]; then s="${s:+$s · }folder is gone"
    elif [ -n "$(changed_files "${WT_PATH[$1]}")" ]; then s="${s:+$s · }dirty"
    fi
    REPLY=$s
}

ROW_TREE=() ROW_DEPTH=() ROW_NAME=() ROW_WT=() ROW_STATE=()
walk() { # <root> <indent> <level> - adds the worktrees below <root>, -1 for the top
    local i kids=() last tree next
    for i in "${!WT_PATH[@]}"; do [ "${PARENT[i]}" != "$1" ] || kids+=("$i"); done
    [ ${#kids[@]} -gt 0 ] || return 0
    last=${kids[${#kids[@]} - 1]}
    for i in "${kids[@]}"; do
        if [ "$1" = -1 ]; then tree= next=
        elif [ "$i" = "$last" ]; then tree="$2└─ " next="$2   "
        else tree="$2├─ " next="$2│  "
        fi
        state "$i"
        ROW_TREE+=("$tree") ROW_WT+=("$i") ROW_STATE+=("$REPLY")
        ROW_NAME+=("${WT_BRANCH[i]:-(detached)}")
        # 3 columns per level, whatever ${#tree} makes of the line characters
        ROW_DEPTH+=("$(($3 * 3))")
        walk "$i" "$next" $(($1 == -1 ? 1 : $3 + 1))
    done
}
walk -1 '' 0

name_w=0 state_w=0
for r in "${!ROW_WT[@]}"; do
    w=$((ROW_DEPTH[r] + ${#ROW_NAME[r]})); [ $w -le $name_w ] || name_w=$w
    s=${ROW_STATE[r]//·/.}; [ ${#s} -le $state_w ] || state_w=${#s}
done
for r in "${!ROW_WT[@]}"; do
    i=${ROW_WT[r]} mark=' ' s=${ROW_STATE[r]//·/.}
    [ ! "${WT_PATH[i]}" -ef "$CURRENT" ] || mark='*'
    printf '%s %s%*s  %s  %s%*s  %s\n' "$mark" \
        "$C_DIM${ROW_TREE[r]}$C_BRANCH${ROW_NAME[r]}$C_OFF" $((name_w - ROW_DEPTH[r] - ${#ROW_NAME[r]})) '' \
        "$C_GOOD$(git --no-pager log -1 --date='format:%Y-%m-%d %H:%M' --format=%cd "${WT_SHA[i]}" -- 2>/dev/null || printf '%16s' '')$C_OFF" \
        "$C_WARN${ROW_STATE[r]}$C_OFF" $((state_w - ${#s})) '' \
        "$C_DIM${WT_PATH[i]/#$HOME/~}$C_OFF"
done
