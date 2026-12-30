#!/bin/bash
# git/tests/run.sh [name ...] - test the br* and wt* scripts, and the ac and amend
# aliases, in throwaway repos.
# Not installed. Touches nothing outside a temporary folder.

SCRIPTS=$(cd "${0%/*}/../scripts" && pwd)
TMP=$(cd "$(mktemp -d "${TMPDIR:-/tmp}/git-scripts.XXXXXX")" && pwd -P)
trap 'rm -rf "$TMP"' EXIT
export GIT_CONFIG_GLOBAL=$TMP/gitconfig GIT_CONFIG_NOSYSTEM=1 GIT_EDITOR=false
git config --global user.name Test
git config --global user.email test@example.com
git config --global init.defaultBranch main
git config --global advice.mergeConflict false
for s in brls brclean wtls wtclean wtdrop wtland; do git config --global "alias.$s" "!'$SCRIPTS/$s.sh'"; done
for s in ac amend; do git config --global "alias.$s" "$(git config -f "$SCRIPTS/../.gitconfig" "alias.$s")"; done

# a ps that knows three processes: 222 is Claude, 333 is not, 444 is Claude with
# its start time shown in another time zone. Every other pid but ours is gone.
mkdir "$TMP/bin"
cat >"$TMP/bin/ps" <<'PS'
#!/bin/bash
case "$2 $4" in
    '222 lstart=') echo 'Wed Dec 30 08:00:00 2026' ;;
    '333 lstart='|'444 lstart=') echo 'Wed Dec 30 11:00:00 2026' ;;
    '222 command='|'444 command=') echo '/opt/bin/claude' ;;
    '333 command=') echo '/usr/bin/vim' ;;
    [234]*' lstart='|1*' lstart=') exit 1 ;;
esac
PS
chmod +x "$TMP/bin/ps"
PATH=$TMP/bin:$PATH

# ---------------------------------------------------------------- helpers ---

clock=1790000000
tick() { clock=$((clock + 60)); export GIT_COMMITTER_DATE="$clock +0000" GIT_AUTHOR_DATE="$clock +0000"; }
commit() { # <folder> <file> [content]
    tick; printf '%s\n' "${3:-$2}" >"$1/$2"; git -C "$1" add -- "$2"; git -C "$1" commit -qm "add $2"
}
worktree() { tick; git -C "$REPO" worktree add -q -b "$1" "$WT/$2" "$3"; } # <branch> <folder> <from>
merge() { tick; git -C "$1" merge -q --no-edit "${@:2}"; }                 # <folder> <args>
lock() { git -C "$REPO" worktree lock --reason "claude session x (pid $2 start Wed Dec 30 08:00:00 2026)" "$WT/$1"; }

new_repo() {
    REPO=$TMP/$1/repo WT=$TMP/$1/repo/.claude/worktrees
    git init -q --bare "$TMP/$1/remote.git"
    git init -q "$REPO"
    echo .env >"$REPO/.gitignore"
    echo .claude/ >>"$REPO/.gitignore"
    git -C "$REPO" add .gitignore
    commit "$REPO" base
    git -C "$REPO" remote add origin "$TMP/$1/remote.git"
    git -C "$REPO" push -q -u origin main
    cd "$REPO" || exit 1
}
# what implement-spec leaves behind: a root with three merged tickets (the first
# a fast-forward), and next to it unrelated worktrees
spec_repo() {
    new_repo "$1"
    worktree feat root main
    commit "$WT/root" spec
    worktree t1 agent-1 feat;                  commit "$WT/agent-1" one;   merge "$WT/root" t1
    worktree worktree-agent-2 agent-2 main;    git -C "$WT/agent-2" reset -q --hard feat
    commit "$WT/agent-2" two
    worktree t3 agent-3 feat;                  commit "$WT/agent-3" three; merge "$WT/root" t3
    merge "$WT/root" worktree-agent-2
    worktree other other main;                 commit "$WT/other" other
    worktree fresh fresh main
}

run() { tick; OUT=$("$@" 2>&1 </dev/null); RC=$?; }
answer() { local a=$1; shift; tick; OUT=$(printf '%s\n' "$a" | "$@" 2>&1); RC=$?; }
fail() { FAILED=1; printf '    line %s: %s\n' "${BASH_LINENO[1]}" "$1"; printf '%s\n' "$OUT" | sed 's/^/      | /'; }
ok() { [ $RC -eq 0 ] || fail "exit code $RC"; }
not_ok() { [ $RC -ne 0 ] || fail 'should have failed'; }
has() { local s; for s in "$@"; do case $OUT in *"$s"*) ;; *) fail "missing: $s" ;; esac; done; }
hasnt() { local s; for s in "$@"; do case $OUT in *"$s"*) fail "unexpected: $s" ;; esac; done; }
line() { printf '%s\n' "$OUT" | grep -Eq -- "$1" || fail "no line like: $1"; }
branches() { local b; b=$(git -C "$REPO" for-each-ref --format='%(refname:short)' refs/heads | paste -sd ' ' -); [ "$b" = "$*" ] || fail "branches are: $b"; }
folders() { local f; f=$(cd "$WT" && ls | paste -sd ' ' -); [ "$f" = "$*" ] || fail "worktrees are: $f"; }

# ------------------------------------------------------------------ wtland ---

test_land_squashes_and_drops_the_family() {
    spec_repo $1
    run git wtland feat -m 'feat: all of it' -y; ok
    has 'Squash feat into main'
    branches fresh main other
    folders fresh other
    [ "$(git log --format=%s | head -2 | paste -sd '|' -)" = 'feat: all of it|add base' ] || fail 'not one commit on main'
    [ -f one ] && [ -f two ] && [ -f three ] || fail 'work is missing'
    [ -z "$(git status --porcelain)" ] || fail 'left a mess'
}
test_land_by_folder_and_path() {
    spec_repo $1
    run git wtland root -n; ok; has 'Squash feat into main'
    run git wtland .claude/worktrees/root/ -n; ok; has 'Squash feat into main'
    cd .claude && run git wtland worktrees/root -n; ok; has 'Squash feat into main'
    run git wtland nope -n; not_ok; has 'no local branch or worktree'
}
test_land_dry_run_and_no_change_nothing() {
    spec_repo $1
    local before; before=$(git for-each-ref; git worktree list)
    run git wtland feat -n; ok; line '^Drop +feat'; line '^Drop +t1'; line '^Drop +worktree-agent-2'; line '^Drop +t3'; hasnt other fresh '[y/N]'
    answer n git wtland feat -m x; not_ok; has Cancelled
    run git wtland feat -m x; not_ok; has Cancelled
    [ "$before" = "$(git for-each-ref; git worktree list)" ] || fail 'something changed'
}
test_land_message() {
    spec_repo $1
    run git wtland feat -y; not_ok; has '-y needs a message'
    printf '#!/bin/bash\ncp "$1" "%s/seen"\n' "$TMP" >"$TMP/bin/ed-empty"
    printf '#!/bin/bash\n{ echo "from the editor"; cat "$1"; } >"$1.new"; mv "$1.new" "$1"\n' >"$TMP/bin/ed-write"
    chmod +x "$TMP"/bin/ed-*
    GIT_EDITOR=ed-empty answer y git wtland feat; not_ok; has 'Empty message'
    grep -q '^#.*add two' "$TMP/seen" || fail 'template does not list the commits'
    GIT_EDITOR=false answer y git wtland feat; not_ok; has 'editor failed'
    branches feat fresh main other t1 t3 worktree-agent-2
    GIT_EDITOR=ed-write answer y git wtland feat; ok
    [ "$(git log -1 --format=%B)" = 'from the editor' ] || fail 'wrong message'
}
test_land_stops_on_conflict() {
    new_repo $1
    worktree feat root main; commit "$WT/root" base theirs; commit "$REPO" base ours
    local head; head=$(git rev-parse HEAD)
    run git wtland feat -m x -y -f; not_ok; has conflicts base
    [ "$head" = "$(git rev-parse HEAD)" ] && [ -z "$(git status --porcelain)" ] || fail 'something changed'
    folders root
}
test_land_stops_on_dirty_or_live() {
    spec_repo $1
    echo x >"$WT/root/notes.md"
    run git wtland feat -m x -y; not_ok; has 'uncommitted changes: notes.md'
    rm "$WT/root/notes.md"; lock root 222
    run git wtland feat -m x -y; not_ok; has 'session running'
    echo x >mine
    run git wtland feat -m x -y -f; not_ok; has 'main has uncommitted changes' mine
    rm mine
    run git wtland feat -m x -yf; ok
    folders fresh other
}
test_land_keeps_unfinished_tickets() {
    spec_repo $1
    commit "$WT/agent-1" late; echo x >"$WT/agent-3/three"
    run git wtland feat -m x -y; ok
    line '^Keep +t1 +1 commit\(s\) never merged into feat'; line '^Keep +t3 +uncommitted changes: three'
    branches fresh main other t1 t3
}
test_land_undoes_a_failed_commit() {
    spec_repo $1
    printf '#!/bin/sh\nexit 1\n' >.git/hooks/pre-commit; chmod +x .git/hooks/pre-commit
    run git wtland feat -m x -y; not_ok; has 'main is as it was'
    [ -z "$(git status --porcelain)" ] || fail 'left a mess'
    branches feat fresh main other t1 t3 worktree-agent-2
}
test_land_refuses_nonsense() {
    spec_repo $1
    run git wtland main -m x -y; not_ok; has 'long-lived'
    run git wtland fresh -m x -y; not_ok; has 'nothing to land'
    run git wtland feat 'old style message'; not_ok; has usage
    run git wtland feat --only; not_ok; has 'unknown option'
}
test_land_does_not_take_the_parent_branch() {
    new_repo $1
    worktree parent parent main; commit "$WT/parent" parent
    worktree feat root parent;   commit "$WT/root" feat
    run git wtland feat -m x -y; ok
    line '^Keep +parent +older than feat'
    branches main parent
}

test_land_a_renamed_root() {
    spec_repo $1
    tick; git branch -m feat chore/renamed
    run git wtland root -m x -y; ok
    branches fresh main other
}

# ------------------------------------------------------------------ wtdrop ---

test_drop_unlanded() {
    spec_repo $1
    local sha; sha=$(git rev-parse --short feat)
    echo secret >"$WT/agent-1/.env"
    run git wtdrop feat -y; ok
    has "not landed (restore: git branch feat $sha)" 'also deletes ignored: .env'
    branches fresh main other; folders fresh other
}
test_drop_only() {
    spec_repo $1
    run git wtdrop --only feat -y; ok
    branches fresh main other t1 t3 worktree-agent-2
}
test_drop_after_normal_merge() {
    spec_repo $1
    merge . --no-ff feat; commit . later
    run git wtdrop feat -y; ok; hasnt 'not landed'
    branches fresh main other
}
test_drop_after_fast_forward() {
    spec_repo $1
    merge . --ff-only feat
    run git wtdrop feat -y; ok
    branches fresh main other
}
test_drop_does_not_take_others_that_landed_before() {
    spec_repo $1
    merge . --no-ff other; merge "$WT/root" main; merge . --no-ff feat
    run git wtdrop feat -y; ok
    branches fresh main other
}
test_drop_protects() {
    spec_repo $1
    run git wtdrop main -y -f; not_ok; has 'long-lived'
    cd "$WT/root" && run git wtdrop feat -y -f; not_ok; has 'you are in it'
    cd "$REPO" && git switch -q -c mine && cd "$WT/other" && run git wtdrop mine -y -f; not_ok; has 'main checkout'
}
test_drop_keeps_worktree_with_a_kept_one_inside() {
    new_repo $1
    worktree feat root main; commit "$WT/root" spec
    tick; git -C "$WT/root" worktree add -q -b t1 "$WT/root/.claude/worktrees/in" feat
    echo x >"$WT/root/.claude/worktrees/in/precious"
    run git wtdrop feat -y; ok; has 'is inside it'
    [ -f "$WT/root/.claude/worktrees/in/precious" ] || fail 'lost work'
    rm "$WT/root/.claude/worktrees/in/precious"
    run git wtdrop feat -y; ok
    branches main; folders ''
}
test_drop_detached() {
    new_repo $1
    git worktree add -q --detach "$WT/loose" main; commit "$WT/loose" x
    run git wtdrop loose -y; ok; has 'git branch <name>'
    folders ''
}

# ----------------------------------------------------------------- wtclean ---

test_clean_takes_only_finished() {
    spec_repo $1
    git merge -q --squash feat >/dev/null; tick; git commit -qm squashed; commit . one 'edited again'
    run git wtclean -n; ok; hasnt '[y/N]'
    line '^Drop +feat'; line '^Drop +fresh'; line '^Keep +other +1 commit\(s\) not landed'
    answer n git wtclean; not_ok; branches feat fresh main other t1 t3 worktree-agent-2
    answer y git wtclean; ok; has '[y/N]'
    git show-ref -q refs/heads/feat && fail 'feat is still there'
    git show-ref -q refs/heads/other || fail 'other is gone'
}
test_clean_locks() {
    new_repo $1
    for p in 111 222 333 444; do worktree b$p w$p main; lock w$p $p; done
    worktree byhand hand main; git worktree lock --reason 'mine' "$WT/hand"
    run git wtclean -y; ok
    line '^Drop +b111 +stale lock: pid 111 is gone'; line '^Drop +b333 +stale lock: pid 333 is another'
    line '^Keep +b222 +session running'; line '^Keep +b444 +session running'; line '^Keep +byhand +locked by hand: mine'
    branches b222 b444 byhand main
    run git wtclean -y -f; ok; branches main
}
test_clean_protects_dirty() {
    new_repo $1
    worktree a a main; echo x >"$WT/a/new"; worktree develop dev main
    run git wtclean -y; ok; line '^Keep +a +uncommitted changes: new'; branches a develop main
    run git wtclean -y -f; ok; has 'LOST: uncommitted'; branches develop main
}
test_clean_missing_folder() {
    new_repo $1
    worktree a a main; rm -rf "${WT:?}/a"
    run git wtclean -y; ok; branches main
}

# ---------------------------------------------------------------- branches ---

branch_repo() {
    new_repo $1
    git branch landed; git switch -q -c wip; commit . wip; git switch -q main
    git branch pushed; git push -q origin pushed
    git branch gone; git push -q -u origin gone; git push -q origin :gone
    git branch develop; worktree busy busy main
    git push -q origin main:faraway
}
test_brls_groups() {
    branch_repo $1
    run git brls; ok
    [ "$(printf '%s\n' "$OUT" | sed -E 's/^[*+ ] //; s/ .*//' | paste -sd ' ' -)" = 'Mixed main pushed  Local busy develop gone landed wip  Remote origin/faraway' ] || fail 'wrong groups'
    line '^\* main'; line '^\+ busy'
}
test_brclean() {
    branch_repo $1
    local sha; sha=$(git rev-parse --short wip)
    run git brclean -n; ok; branches busy develop gone landed main pushed wip
    run git brclean -y; ok
    has "1 commit(s) not landed (restore: git branch wip $sha)"; line '^Keep +busy +checked out in'; line '^Keep +develop'
    branches busy develop main pushed
    git branch wip "$sha" || fail 'restore does not work'
}

# -------------------------------------------------------------------- wtls ---

test_wtls_tree() {
    spec_repo $1
    commit "$WT/agent-1" late; echo x >"$WT/agent-3/new"; lock root 222
    run git wtls; ok
    line '^\* main .* main checkout .*/repo$'
    line '^  feat .*20[0-9-]+ [0-9:]+ .* 5 ahead · session running .*/root$'
    line '^  ├─ t1 .* 1 not in root .*/agent-1$'
    line '^  ├─ worktree-agent-2 .* merged into root .*/agent-2$'
    line '^  └─ t3 .* merged into root · dirty'
    line '^  other .* 1 ahead'; line '^  fresh .* landed'
}
test_help() {
    new_repo $1
    for s in brls brclean wtls wtclean wtdrop wtland; do run "$SCRIPTS/$s.sh" -h; ok; line "^git $s"; hasnt lib.sh; done
}

# ----------------------------------------------------------------- aliases ---

log_is() { local l; l=$(git log --format=%s | paste -sd '|' -); [ "$l" = "$1" ] || fail "log is: $l"; }
test_ac() {
    new_repo $1
    echo x >new
    run git ac; not_ok; has usage
    run git ac old style; not_ok; has usage
    run git ac -m two words; not_ok; has usage
    run git ac -m ''; not_ok; has usage
    [ "$(git status --porcelain)" = '?? new' ] || fail 'staged something'
    run git ac -m 'it is "$HOME"  new'; ok
    log_is 'it is "$HOME"  new|add base'
    [ -z "$(git status --porcelain)" ] || fail 'left a mess'
}
test_amend() {
    new_repo $1
    commit . second
    run git amend -m 'only a "new"  message'; ok; log_is 'only a "new"  message|add base'
    run git amend; ok; log_is 'only a "new"  message|add base'
    echo x >new
    run git amend old style; not_ok; has usage
    run git amend -m; not_ok; has usage
    run git amend -m two words; not_ok; has usage
    run git amend -m one -m two; not_ok; has usage
    run git amend --reset-author -m; not_ok; has usage
    [ "$(git status --porcelain)" = '?? new' ] || fail 'staged something'
    run git amend; ok; log_is 'only a "new"  message|add base'
    [ "$(git show --format= --name-only | paste -sd ' ' -)" = 'new second' ] || fail 'new is not in the commit'
    echo y >new
    run git amend -m both; ok; log_is 'both|add base'
    [ "$(git show HEAD:new)" = y ] || fail 'change is not in the commit'
    git commit -q --allow-empty -m empty
    run git amend -m reworded; ok; log_is 'reworded|both|add base'
}
test_amend_reset_author() {
    new_repo $1
    local flags
    for flags in '--reset-author' '--reset-author -m new' '-m newer --reset-author'; do
        git commit -q --amend --no-edit --author='Other <other@example.com>'
        run git amend; ok
        [ "$(git log -1 --format=%an)" = Other ] || fail 'the author changed without the flag'
        run git amend $flags; ok
        [ "$(git log -1 --format=%an)" = Test ] || fail "the author is not reset by $flags"
    done
    log_is newer
}

# --------------------------------------------------------------------- run ---

[ $# -gt 0 ] || set -- $(declare -F | awk '$3 ~ /^test_/ { print $3 }')
bad=0
for t in "$@"; do
    FAILED=
    cd "$TMP" && $t "$t"
    if [ -n "$FAILED" ]; then echo "FAIL $t"; bad=$((bad + 1)); else echo "ok   $t"; fi
done
echo "$(($# - bad)) of $# passed"
[ $bad -eq 0 ]
