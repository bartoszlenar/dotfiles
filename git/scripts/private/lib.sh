# lib.sh - what the br* and wt* scripts share. Sourced, never run on its own.
# Works in bash 3.2, the one that macOS ships.
#
# The scripts that delete things all go the same way: fill a plan with plan_drop
# and plan_keep, print it, ask once, then run it. Every check is made again right
# before a deletion, because the plan can be minutes old by then.
#
# Functions with a single result put it in REPLY.

# Git sets these for aliases, and they would override `git -C <other worktree>`.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE

LONG_LIVED='main master dev develop'
TAB=$'\t'
NL=$'\n'

C_OFF= C_HEAD= C_BRANCH= C_DIM= C_GOOD= C_WARN= C_BAD=
if [ -t 1 ] && [ -z "$NO_COLOR" ]; then
    C_OFF=$'\033[0m' C_HEAD=$'\033[38;5;183m' C_BRANCH=$'\033[38;5;111m' C_DIM=$'\033[38;5;245m'
    C_GOOD=$'\033[38;5;151m' C_WARN=$'\033[38;5;216m' C_BAD=$'\033[38;5;211m'
fi

die() { printf 'error: %s\n' "$*" >&2; exit 1; }

# the comment block at the top of the script that is running
usage() { sed -n '2,/^$/s/^# \{0,1\}//p' "$0"; }

# parse_args <allowed> "$@" - allowed is the letters of the flags that the script
# takes: n(dry-run) y(es) f(orce) o(nly) m(essage).
# Sets DRY YES FORCE ONLY to 1 or nothing, MSG, and ARGS to everything else.
parse_args() {
    local allowed=$1 a o
    shift
    DRY= YES= FORCE= ONLY= MSG= ARGS=()
    while [ $# -gt 0 ]; do
        a=$1; shift
        case $a in
            -h|--help) usage; exit 0 ;;
            -n|--dry-run) o=n ;;
            -y|--yes) o=y ;;
            -f|--force) o=f ;;
            --only) o=o ;;
            -m|--message) o=m ;;
            --message=*) o=m; set -- "${a#*=}" "$@" ;;
            -[nyf]?*) set -- "${a:0:2}" "-${a:2}" "$@"; continue ;;
            --) ARGS+=("$@"); break ;;
            -*) die "unknown option $a (see -h)" ;;
            *) ARGS+=("$a"); continue ;;
        esac
        case $allowed in *$o*) ;; *) die "unknown option $a (see -h)" ;; esac
        case $o in
            n) DRY=1 ;;
            y) YES=1 ;;
            f) FORCE=1 ;;
            o) ONLY=1 ;;
            m) [ -n "$1" ] || die "$a needs a message"; MSG=$1; shift ;;
        esac
    done
}

confirm() { # <question>
    local a=
    [ -z "$YES" ] || return 0
    printf '%s [y/N] ' "$1"
    read -r a || echo
    case $a in y|Y|yes|Yes|YES) return 0 ;; esac
    echo 'Cancelled, nothing changed.'
    return 1
}

fetch() {
    git fetch --all --prune --quiet || echo 'Fetch failed, using cached info.' >&2
}

short() { git rev-parse --short "$1"; }

# ----------------------------------------------------------------- commits ---

contains() { git merge-base --is-ancestor "$2" "$1" 2>/dev/null; } # <where> <commit>

# landed_in <where> <commit> - is all the work of <commit> in <where>? True when
# it was merged, when merging it would change nothing, or when a commit in <where>
# is its squash (this one still works after the same lines were edited again).
landed_in() {
    local base squash
    contains "$1" "$2" && return 0
    [ "$(git merge-tree --write-tree "$1" "$2" 2>/dev/null)" = "$(git rev-parse "$1^{tree}")" ] && return 0
    base=$(git merge-base "$1" "$2") || return 1
    squash=$(git commit-tree "$2^{tree}" -p "$base" -m squash 2>/dev/null) || return 1
    [[ $(git cherry "$1" "$squash" 2>/dev/null) == -* ]]
}

# load_targets [HEAD] - the places where finished work ends up: the long-lived
# branches, here and on the remotes, and with HEAD also the current branch.
load_targets() {
    local r s seen=' ' b
    TARGET_REF=() TARGET_SHA=()
    set -- ${1:+"$(git symbolic-ref -q HEAD || echo HEAD)"}
    for b in $LONG_LIVED; do set -- "$@" "refs/heads/$b" "refs/remotes/*/$b"; done
    while IFS=$TAB read -r r s; do
        [ -n "$s" ] || continue
        case $seen in *" $s "*) continue ;; esac
        seen="$seen$s "
        TARGET_REF+=("$r") TARGET_SHA+=("$s")
    done <<EOF
$([ "$1" != HEAD ] || printf 'HEAD\t%s\n' "$(git rev-parse HEAD)")
$(git for-each-ref --format='%(refname)%09%(objectname)' "$@" 'refs/remotes/*/HEAD')
EOF
}

landed() { # <commit>
    local t
    for t in "${TARGET_SHA[@]}"; do landed_in "$t" "$1" && return 0; done
    return 1
}

# unlanded_note <branch or nothing> <commit> - how much would be lost, and how to
# get it back
unlanded_note() {
    REPLY="$(git rev-list --count "$2" --not "${TARGET_SHA[@]}") commit(s) not landed (restore: git branch ${1:-<name>} $(short "$2"))"
}

# born <branch> - when it was created (unix time), 0 when git no longer knows
born() {
    REPLY=$(git reflog show --date=unix --format='%gd %gs' "refs/heads/$1" -- 2>/dev/null |
        sed -n '$s/.*@{\([0-9]*\)} branch: Created from.*/\1/p')
    REPLY=${REPLY:-0}
}

# ---------------------------------------------------------------- branches ---

is_long_lived() { case " $LONG_LIVED " in *" $1 "*) return 0 ;; esac; return 1; }

# Prints "<kind>\t<branch>" for every local branch. It is `mixed` when it tracks a
# remote branch that exists or a remote has a branch with its name, else `local`.
branch_kinds() {
    {
        git for-each-ref --format='%(refname:lstrip=3)' refs/remotes
        git for-each-ref --format='%(refname:lstrip=2)%09%(upstream)%09%(upstream:track)' refs/heads
    } | awk -F'\t' '
        NF == 1 { remote[$1]; next }
        { print (($1 in remote) || ($2 ~ /^refs\/remotes\// && $3 != "[gone]") ? "mixed" : "local") "\t" $1 }'
}

# --------------------------------------------------------------- worktrees ---

# Fills WT_*, one entry per worktree. Number 0 is always the main checkout.
load_worktrees() {
    local line i=-1
    WT_PATH=() WT_SHA=() WT_BRANCH=() WT_LOCKED=() WT_REASON=()
    while IFS= read -r -d '' line; do
        case $line in
            'worktree '*) i=$((i + 1)); WT_PATH[i]=${line#worktree } WT_SHA[i]= WT_BRANCH[i]= WT_LOCKED[i]= WT_REASON[i]= ;;
            'HEAD '*) WT_SHA[i]=${line#HEAD } ;;
            'branch '*) WT_BRANCH[i]=${line#branch refs/heads/} ;;
            locked*) WT_LOCKED[i]=1; line=${line#locked}; WT_REASON[i]=${line# } ;;
        esac
    done < <(git worktree list --porcelain -z)
    [ $i -ge 0 ]
}

# the scripts that work on worktrees start with this
init_worktrees() {
    CURRENT=$(git rev-parse --show-toplevel) || exit 1
    CURRENT_BRANCH=$(git symbolic-ref -q --short HEAD)
    load_worktrees || exit 1
}

worktree_of() { # <branch>, REPLY is -1 when it has none
    for ((REPLY = ${#WT_PATH[@]} - 1; REPLY >= 0; REPLY--)); do
        [ "${WT_BRANCH[REPLY]}" != "$1" ] || return 0
    done
    return 1
}

# find_source <branch, path or folder name> - sets SRC_BRANCH (empty when
# detached), SRC_SHA, SRC_WT (-1 when it has no worktree) and SRC_NAME
find_source() {
    local arg=${1%/} i path found=
    if git show-ref --verify --quiet "refs/heads/$1"; then
        worktree_of "$1"
        SRC_WT=$REPLY SRC_BRANCH=$1 SRC_NAME=$1
        SRC_SHA=$(git rev-parse "refs/heads/$1")
        return
    fi
    # an alias starts at the top of the worktree, GIT_PREFIX is where you were
    path=$arg
    case $arg in /*) ;; *) path=$PWD/$GIT_PREFIX$arg ;; esac
    for i in "${!WT_PATH[@]}"; do
        if [ "${WT_PATH[i]}" = "$path" ] || [ "${WT_PATH[i]}" -ef "$path" ]; then found=$i; break; fi
        [ "${WT_PATH[i]##*/}" = "$arg" ] || continue
        [ -z "$found" ] || die "more than one worktree folder is named $arg, use the branch or the path"
        found=$i
    done
    [ -n "$found" ] || die "no local branch or worktree matches $1 (see git wtls)"
    SRC_WT=$found SRC_BRANCH=${WT_BRANCH[found]} SRC_SHA=${WT_SHA[found]}
    SRC_NAME=${SRC_BRANCH:-${WT_PATH[found]}}
}

# check_lock <reason> - says in REPLY what holds the lock, true if it is stale.
# Claude writes its pid and start time in the reason. When in doubt, it is live.
check_lock() {
    local pid now was
    pid=$(printf '%s' "$1" | sed -n 's/^claude .*(pid \([0-9][0-9]*\).*/\1/p')
    [ -n "$pid" ] || { REPLY="locked by hand${1:+: $1}"; return 1; }
    ps -p $$ >/dev/null 2>&1 || { REPLY="locked, cannot check pid $pid"; return 1; }
    now=$(LC_ALL=C ps -p "$pid" -o lstart= 2>/dev/null | xargs)
    [ -n "$now" ] || { REPLY="stale lock: pid $pid is gone"; return 0; }
    was=$(printf '%s' "$1" | sed -n 's/.* start \(.*\))$/\1/p' | xargs)
    REPLY='session running'
    [ -n "$was" ] && [ "$was" != "$now" ] || return 1
    # Another start time: the pid was reused, or only the time zone changed.
    case $(ps -p "$pid" -o command= 2>/dev/null) in *[Cc]laude*) return 1 ;; esac
    REPLY="stale lock: pid $pid is another program now"
}

is_inside() { case $1 in "$2"/*) return 0 ;; esac; return 1; } # <path> <folder>

# changed_files <worktree path> - uncommitted and untracked files, one per line.
# Worktrees that sit inside this one are not its files.
changed_files() {
    local e skip= p
    git -C "$1" status --porcelain >/dev/null 2>&1 || return 1
    while IFS= read -r -d '' e; do
        [ -z "$skip" ] || { skip=; continue; }
        case $e in R*|C*|?R*|?C*) skip=1 ;; esac
        e=${e:3}
        for p in "${WT_PATH[@]}"; do [ "$1/${e%/}" != "$p" ] || continue 2; done
        printf '%s\n' "$e"
    done < <(git -C "$1" status --porcelain -z --untracked-files=all)
}

# inspect <worktree number> - BLOCK is why only --force may remove it, NOTE is
# what else there is to know. Both are empty when there is nothing to say.
inspect() {
    local p=${WT_PATH[$1]} files n
    BLOCK= NOTE=
    [ "$1" -ge 0 ] || { NOTE='no worktree'; return; }
    if [ -n "${WT_LOCKED[$1]}" ]; then
        if check_lock "${WT_REASON[$1]}"; then NOTE=$REPLY; else BLOCK=$REPLY; fi
    fi
    [ -d "$p" ] || { NOTE="${NOTE:+$NOTE, }folder is already gone"; return; }
    if ! files=$(changed_files "$p"); then
        BLOCK="${BLOCK:+$BLOCK, }cannot check for changes"
    elif [ -n "$files" ]; then
        n=$(printf '%s\n' "$files" | wc -l)
        files=$(printf '%s\n' "$files" | head -3 | paste -sd ' ' -)
        [ "$n" -le 3 ] || files="$files and $((n - 3)) more"
        BLOCK="${BLOCK:+$BLOCK, }uncommitted changes: $files"
    fi
    files=$(git -C "$p" status --porcelain --ignored 2>/dev/null | sed -n 's/^!! //p' | paste -sd ' ' -)
    [ -z "$files" ] || NOTE="${NOTE:+$NOTE, }also deletes ignored: $files"
}

# never <branch> <worktree number> - true when not even --force may delete it
never() {
    REPLY=
    if [ -n "$1" ] && is_long_lived "$1"; then REPLY='long-lived branch'
    elif [ "$2" -ge 0 ] && [ "${WT_PATH[$2]}" -ef "$CURRENT" ]; then REPLY='you are in it'
    elif [ -n "$1" ] && [ "$1" = "$CURRENT_BRANCH" ]; then REPLY='current branch'
    elif [ "$2" = 0 ]; then REPLY='it is in the main checkout'
    fi
    [ -n "$REPLY" ]
}

# -------------------------------------------------------------------- plan ---

DROP_BRANCH=() DROP_SHA=() DROP_PATH=() DROP_NOTE=() KEEP_NAME=() KEEP_WHY=()

plan_keep() { KEEP_NAME+=("$1") KEEP_WHY+=("$2"); }

# plan_drop <branch or nothing> <sha> <worktree number> [note] - goes to the keep
# list instead when something protects it
plan_drop() {
    local name=${1:-${WT_PATH[$3]}} note=$4
    if never "$1" "$3"; then plan_keep "$name" "$REPLY"; return; fi
    inspect "$3"
    if [ -n "$BLOCK" ] && [ -z "$FORCE" ]; then plan_keep "$name" "$BLOCK (use -f)"; return; fi
    note="${note:+$note, }${BLOCK:+LOST: $BLOCK, }${NOTE:+$NOTE, }"
    DROP_BRANCH+=("$1") DROP_SHA+=("$2") DROP_NOTE+=("${note%, }")
    if [ "$3" -ge 0 ]; then DROP_PATH+=("${WT_PATH[$3]}"); else DROP_PATH+=(''); fi
}

# Deleting a worktree also deletes the ones inside its folder, so it has to stay
# when one of those does.
plan_settle() {
    local i p again=1 paths
    while [ -n "$again" ]; do
        again=
        paths=$NL$(printf '%s\n' "${DROP_PATH[@]}")$NL
        for i in "${!DROP_PATH[@]}"; do
            [ -n "${DROP_PATH[i]}" ] || continue
            for p in "${WT_PATH[@]}"; do
                is_inside "$p" "${DROP_PATH[i]}" || continue
                case $paths in *"$NL$p$NL"*) continue ;; esac
                plan_keep "${DROP_BRANCH[i]:-${DROP_PATH[i]}}" "worktree $p is inside it"
                unset "DROP_BRANCH[i]" "DROP_SHA[i]" "DROP_PATH[i]" "DROP_NOTE[i]"
                again=1
                break
            done
        done
    done
}

plan_print() {
    local i w=0 name
    for name in "${DROP_BRANCH[@]}" "${KEEP_NAME[@]}"; do [ ${#name} -le $w ] || w=${#name}; done
    for i in "${!DROP_SHA[@]}"; do
        printf "${C_BAD}Drop${C_OFF}  ${C_BRANCH}%-${w}s${C_OFF}  ${C_WARN}%s${C_OFF}\n" "${DROP_BRANCH[i]:-${DROP_PATH[i]} (detached)}" "${DROP_NOTE[i]}"
    done
    for i in "${!KEEP_NAME[@]}"; do
        printf "${C_GOOD}Keep${C_OFF}  %-${w}s  ${C_DIM}%s${C_OFF}\n" "${KEEP_NAME[i]}" "${KEEP_WHY[i]}"
    done
}

plan_size() { # REPLY is e.g. "3 branch(es) and 2 worktree(s)"
    local i b=0 w=0
    for i in "${!DROP_SHA[@]}"; do
        [ -z "${DROP_BRANCH[i]}" ] || b=$((b + 1))
        [ -z "${DROP_PATH[i]}" ] || w=$((w + 1))
    done
    REPLY="$b branch(es) and $w worktree(s)"
}

# plan_ask_and_run - all of it after the plan is made, for the scripts that only
# delete
plan_ask_and_run() {
    plan_settle
    plan_print
    [ ${#DROP_SHA[@]} -gt 0 ] || { echo 'Nothing to delete.'; return 0; }
    [ -z "$DRY" ] || return 0
    plan_size
    confirm "Delete $REPLY?" || return 1
    plan_run
}

plan_run() {
    local i failed=0
    # the longest path first, so worktrees inside other ones go before those
    for i in $(for i in "${!DROP_SHA[@]}"; do echo "${#DROP_PATH[i]} $i"; done | sort -rn | cut -d' ' -f2); do
        drop_one "${DROP_BRANCH[i]}" "${DROP_SHA[i]}" "${DROP_PATH[i]}" || failed=1
    done
    return $failed
}

drop_one() { # <branch> <sha> <path>
    local name=${1:-$3} i n= p
    if [ -n "$1" ] && [ "$(git rev-parse -q --verify "refs/heads/$1")" != "$2" ]; then
        echo "Kept $name (it changed meanwhile)" >&2; return 1
    fi
    if [ -n "$3" ]; then
        load_worktrees
        for i in "${!WT_PATH[@]}"; do
            [ "${WT_PATH[i]}" != "$3" ] || n=$i
            ! is_inside "${WT_PATH[i]}" "$3" || { echo "Kept $name (worktree ${WT_PATH[i]} is inside it)" >&2; return 1; }
        done
        if [ -n "$n" ]; then
            [ "${WT_BRANCH[n]}" = "$1" ] && [ "${WT_SHA[n]}" = "$2" ] || { echo "Kept $name (it changed meanwhile)" >&2; return 1; }
            inspect "$n"
            if [ -n "$FORCE" ]; then
                git worktree remove --force --force -- "$3" || return 1
            else
                [ -z "$BLOCK" ] || { echo "Kept $name ($BLOCK)" >&2; return 1; }
                [ -z "${WT_LOCKED[n]}" ] || git worktree unlock -- "$3" || return 1
                git worktree remove -- "$3" || return 1
            fi
            echo "Removed worktree $3"
        fi
    fi
    [ -z "$1" ] || git branch -D -- "$1"
}

# ------------------------------------------------------------------ family ---

# before_landing <ref> <sha of ref> <commit> - what <ref> was just before <commit>
# got into it, false when git no longer knows
before_landing() {
    local s
    # merged: the first parent of the oldest commit on <ref> that has it
    s=$( { git rev-list --ancestry-path "$3..$2"; echo; git rev-list --first-parent "$3..$2"; } |
        awk '!NF { mainline = 1; next } !mainline { has[$1]; next } $1 in has { last = $1 } END { print last }')
    if [ -n "$s" ]; then
        REPLY=$(git rev-parse -q --verify "$s^1")
        contains "$REPLY" "$3" || return 0
    fi
    # fast-forwarded: only the reflog has it
    while read -r REPLY; do
        contains "$REPLY" "$3" || return 0
    done < <(git reflog show --format=%H "$1" -- 2>/dev/null)
    return 1
}

# plan_family <note> - plans SRC and the ticket worktrees that were made for it.
#
# A ticket branch was created after SRC, its commits are in SRC, and they were
# nowhere else before SRC landed. The age is what tells a ticket from the branch
# that SRC itself was started from: both are fully contained in SRC. Where a branch
# was created from says nothing, agents reset theirs to another branch.
plan_family() {
    local i base= not=() src_born b s p e
    plan_drop "$SRC_BRANCH" "$SRC_SHA" "$SRC_WT" "$1"
    [ -z "$ONLY" ] && [ -n "$SRC_BRANCH" ] || return 0
    for i in "${!TARGET_SHA[@]}"; do
        REPLY=${TARGET_SHA[i]}
        if contains "$REPLY" "$SRC_SHA"; then
            before_landing "${TARGET_REF[i]}" "$REPLY" "$SRC_SHA" || {
                plan_keep '(tickets)' "cannot tell which ones belong to $SRC_BRANCH, try git wtclean"
                return 0
            }
        fi
        not+=("$REPLY")
    done
    born "$SRC_BRANCH"; src_born=$REPLY

    while IFS=$TAB read -r b s; do
        [ -n "$b" ] && [ "$b" != "$SRC_BRANCH" ] && ! is_long_lived "$b" || continue
        base=$(git merge-base "$SRC_SHA" "$s") || continue
        for e in "${not[@]}"; do ! contains "$e" "$base" || continue 2; done
        born "$b"
        if [ "$REPLY" = 0 ]; then
            [ "$base" != "$s" ] || plan_keep "$b" "contained in $SRC_BRANCH, but its age is unknown"
        elif [ "$REPLY" -lt "$src_born" ]; then
            [ "$base" != "$s" ] || plan_keep "$b" "older than $SRC_BRANCH, so not its ticket"
        elif [ "$base" = "$s" ] || landed_in "$SRC_SHA" "$s"; then
            worktree_of "$b"
            plan_drop "$b" "$s" "$REPLY"
        else
            plan_keep "$b" "$(git rev-list --count "$SRC_SHA..$s") commit(s) never merged into $SRC_BRANCH"
        fi
    done < <(git for-each-ref --format='%(refname:lstrip=2)%09%(objectname)' refs/heads)
}
