#!/usr/bin/env zsh
#
# install.zsh - copy dotfiles from this repo to their places on this Mac.
#
# macOS only. It copies, it does not link, and it is safe to re-run.
#
# Usage:
#   ./install.zsh [-n] [-f] [section ...]
#   ./install.zsh -p [-n] [yazi] [bat] [vscode]  only the post-install steps
#   ./install.zsh --list        list the sections
#   ./install.zsh -h, --help    show this help
#
# Pass flags separately (-n -f, not -nf).
#
# Modes:
#   (default)        copy only files that are NOT present on the host
#   -f, --force      copy ALL files, overwriting existing ones
#                    (a file whose content differs is backed up first
#                    as <file>.bak-<timestamp>)
#   -n, --dry-run    change nothing, just list what would happen per file
#                    (-n -f previews a forced run and shows which files differ)
#   -p, --post-install
#                    copy nothing, just run the post-install steps:
#                    ya pkg install (yazi), bat cache --build (bat) and
#                    the missing VS Code extensions (vscode).
#                    A normal run does the first two only when it copied
#                    yazi or bat files. Name sections to run just those.
#                    Can't be combined with -f.
#
# Sections and where they go (all run when none is given):
#   micro      ~/.config/micro/
#   vscode     ~/Library/Application Support/Code/User/settings.json (merged
#              into yours) and the extensions in
#              visual-studio-code/extensions.txt that are missing
#   yazi       ~/.config/yazi/ (runs ya pkg install if anything was copied,
#              then renames plugins/clipboard.yazi to xyenon-clipboard.yazi)
#   spaceship  ~/.spaceshiprc.zsh
#   bat        ~/.config/bat/ (rebuilds the bat cache if anything was copied)
#   kitty      ~/.config/kitty/
#   zsh        ~/.zshenv, ~/.zshrc and ~/.zsh/catppuccin_mocha-zsh-syntax-highlighting.zsh
#   git        settings (aliases, push, ...) in your global git config, and
#              ~/.config/git/scripts/ (the scripts that the longer aliases run)
#   claude     ~/.claude/ (settings.json, keybindings.json, themes/)
#   codex      ~/.codex/config.toml
# ~/.config means $XDG_CONFIG_HOME when set, ~/.zshenv and ~/.zshrc move to $ZDOTDIR and
# ~/.claude to $CLAUDE_CONFIG_DIR and ~/.codex to $CODEX_HOME when those are set.
# The git scripts always go to ~/.config/git/scripts: the aliases have that path in them.
#
# Git settings:
#   Every setting in git/.gitconfig ([alias], [push], any other section) is
#   set with git config --global, one by one. By default only settings you
#   don't have yet are added; -f also overwrites ones whose value differs
#   (no backup file, the output shows the old value). Nothing else in your
#   global config is touched.
#   The longer aliases only point at a script. Those are in git/scripts/ and
#   are copied to ~/.config/git/scripts/ like any other file: missing ones are
#   added, -f overwrites the ones that differ and backs them up first.
#
# Claude and VS Code settings:
#   An existing ~/.claude/settings.json or VS Code settings.json is merged
#   with the repo one (needs jq) instead of replaced, so settings that only
#   this Mac has stay. By default only the repo settings you don't have yet
#   are added; -f also overwrites ones whose value differs. The old file is
#   backed up first. The merge needs plain JSON: if a file has comments or
#   trailing commas (VS Code allows them), it is reported FAILED and left alone.
#
# Output tags:
#   created / would create          new file or git setting
#   overwritten / would overwrite   -f replaced one that differed
#   merged / would merge            repo settings added to a JSON file
#   skip                            already there, left alone (without -f)
#   identical                       already matches the repo
#   CONFLICT                        a directory is where a file should go
#   MISSING                         expected file is not in the repo
#   FAILED                          copy, backup, mkdir or git failed
# The exit code is non-zero if anything was CONFLICT, MISSING or FAILED.
#
# Safety:
#   Nothing is deleted, except a symlink that -f replaces with a real file
#   (the link's target is untouched). Don't use sudo: the script refuses to
#   run if your home folder isn't owned by you.
#
# Restoring a backup:
#   mv ~/.zshrc.bak-<timestamp> ~/.zshrc
#
# Edits made on this Mac don't flow back: copy them into the repo yourself.

emulate -L zsh
setopt no_unset pipe_fail extended_glob

# ------------------------------------------------------------------ setup ---

SCRIPT=${0:A}
DOTFILES=${SCRIPT:h}
XDG_CONFIG=${XDG_CONFIG_HOME:-$HOME/.config}
STAMP=$(date +%Y%m%d-%H%M%S)

SECTIONS=(micro vscode yazi spaceship bat kitty zsh git claude codex)

DRY=0
FORCE=0
POST_ONLY=0
typeset -a SELECTED

# counters
integer n_created=0 n_overwritten=0 n_identical=0 n_skipped=0
integer n_missing=0 n_failed=0
integer n_ext_installed=0 n_ext_present=0
integer BAT_CHANGED=0 YAZI_CHANGED=0 VSCODE_POST=0

if [[ -t 1 ]]; then
  c_dim=$'\e[2m'; c_red=$'\e[31m'; c_grn=$'\e[32m'
  c_yel=$'\e[33m'; c_blu=$'\e[34m'; c_bld=$'\e[1m'; c_off=$'\e[0m'
else
  c_dim=; c_red=; c_grn=; c_yel=; c_blu=; c_bld=; c_off=
fi

# prints the comment block at the top of this file (up to the first blank line)
usage() { sed -n '3,/^$/s/^# \{0,1\}//p' "$SCRIPT"; }

# ---------------------------------------------------------------- helpers ---

section() { print -- "\n${c_bld}${c_blu}==> $1${c_off}"; }

# report <tag> <colour> <dest> [note]
# NB: always pass the colour quoted - when stdout isn't a terminal it is empty,
# and an unquoted empty word would be dropped, shifting every argument.
report() {
  local tag=$1 col=$2 dest=$3 note=${4:-}
  printf '  %s%-15s%s %s%s\n' "$col" "$tag" "$c_off" "${dest/#$HOME/~}" \
    "${note:+ ${c_dim}($note)${c_off}}"
}

# install_file <src relative to repo> <absolute dest>
install_file() {
  local src=$DOTFILES/$1 dest=$2 verb past note backup=

  if [[ ! -f $src ]]; then
    report "MISSING" "$c_red" "$1" "source not found in repo"
    (( ++n_missing ))
    return 1
  fi

  if [[ -d $dest && ! -L $dest ]]; then
    report "CONFLICT" "$c_red" "$dest" "a directory is in the way, not touching it"
    (( ++n_failed ))
    return 1
  fi

  note="from $1"

  if [[ -e $dest || -L $dest ]]; then
    if (( ! FORCE )); then
      if [[ -L $dest && ! -e $dest ]]; then
        report "skip" "$c_dim" "$dest" "broken symlink, use -f to replace it"
      else
        report "skip" "$c_dim" "$dest" "already exists"
      fi
      (( ++n_skipped ))
      return 0
    fi
    if [[ -L $dest ]]; then
      note+=", replaces symlink"
    elif cmp -s -- "$src" "$dest"; then
      report "identical" "$c_dim" "$dest" "no change needed"
      (( ++n_identical ))
      return 0
    else
      backup=$dest.bak-$STAMP
      note+=", backup: ${backup:t}"
    fi
    verb=overwrite past=overwritten
  else
    verb=create past=created
  fi

  if (( DRY )); then
    report "would $verb" "$c_yel" "$dest" "$note"
  else
    if ! mkdir -p -- "${dest:h}"; then
      report "FAILED" "$c_red" "$dest" "could not create ${dest:h}"
      (( ++n_failed )); return 1
    fi
    if [[ -n $backup ]] && ! cp -p -- "$dest" "$backup"; then
      report "FAILED" "$c_red" "$dest" "backup failed, file left untouched"
      (( ++n_failed )); return 1
    fi
    [[ -L $dest ]] && rm -f -- "$dest"   # replace the link, don't write through it
    if ! cp -f -- "$src" "$dest"; then
      report "FAILED" "$c_red" "$dest" "copy failed"
      (( ++n_failed )); return 1
    fi
    report "$past" "$c_grn" "$dest" "$note"
  fi

  if [[ $verb == create ]]; then (( ++n_created )); else (( ++n_overwritten )); fi
  return 0
}

# install_json <src relative to repo> <absolute dest>
# Like install_file, but an existing file is merged with the repo one by jq.
# jq's * merges objects deeply and the right side wins, so the order of the
# two files decides who wins: the Mac (normal mode) or the repo (-f).
install_json() {
  local src=$DOTFILES/$1 dest=$2 backup=$2.bak-$STAMP add over note
  [[ -f $src && -f $dest && ! -L $dest ]] || { install_file "$@"; return }
  if (( ! $+commands[jq] )); then
    report "FAILED" "$c_red" "$dest" "jq is needed to merge it (brew install jq)"
    (( ++n_failed )); return 1
  fi
  if ! add=$(jq -s '.[1] * .[0]' -- "$dest" "$src") ||
     ! over=$(jq -s '.[0] * .[1]' -- "$dest" "$src"); then
    report "FAILED" "$c_red" "$dest" "not valid JSON (or $1 isn't)"
    (( ++n_failed )); return 1
  fi
  same() { jq -e --argjson m "$1" '. == $m' -- "$dest" >/dev/null; }

  if same "$over"; then
    report "identical" "$c_dim" "$dest" "has every repo setting"
    (( ++n_identical )); return 0
  fi
  note="from $1"
  if (( FORCE )); then
    add=$over
  elif same "$add"; then
    report "skip" "$c_dim" "$dest" "some settings differ, use -f to overwrite them"
    (( ++n_skipped )); return 0
  elif ! jq -e --argjson m "$add" --argjson o "$over" -n '$m == $o' >/dev/null; then
    note+=", some differ, use -f to overwrite them"
  fi
  note+=", backup: ${backup:t}"

  if (( DRY )); then
    report "would merge" "$c_yel" "$dest" "$note"
  elif cp -p -- "$dest" "$backup" && print -r -- "$add" > "$dest"; then
    report "merged" "$c_grn" "$dest" "$note"
  else
    report "FAILED" "$c_red" "$dest" "backup or write failed"
    (( ++n_failed )); return 1
  fi
  (( ++n_overwritten ))
}

# install_tree <repo dir> <absolute dest dir>
# Installs every regular file under the repo dir, keeping relative paths.
install_tree() {
  local rel=$1 destdir=$2 f sub
  if [[ ! -d $DOTFILES/$rel ]]; then
    report "MISSING" "$c_red" "$rel/" "directory not found in repo"
    (( ++n_missing ))
    return 1
  fi
  for f in $DOTFILES/$rel/**/*(.DN); do
    sub=${f#"$DOTFILES/$rel"/}
    # skip VCS metadata and Finder junk (e.g. a plugin that was git-cloned)
    [[ /$sub == */.git/* || ${f:t} == (.git|.DS_Store) ]] && continue
    install_file "$rel/$sub" "$destdir/$sub"
  done
  return 0
}

# --------------------------------------------------------------- sections ---

section_micro() {
  install_tree micro "$XDG_CONFIG/micro"
}

section_vscode() {
  install_json visual-studio-code/settings.json \
    "$HOME/Library/Application Support/Code/User/settings.json"
  install_extensions visual-studio-code/extensions.txt
}

# install_extensions <list relative to repo>
# Installs the VS Code extensions in the list (one id per line) that the
# `code` command doesn't report as installed yet. -f changes nothing here.
install_extensions() {
  local list=$DOTFILES/$1 ext
  local -a have
  if [[ ! -f $list ]]; then
    report "MISSING" "$c_red" "$1" "source not found in repo"
    (( ++n_missing )); return 1
  fi
  if (( ! $+commands[code] )); then
    print "  ${c_dim}the code command is missing (brew install --cask visual-studio-code), then re-run: ./install.zsh vscode${c_off}"
    return 0
  fi
  local listed
  if ! listed=$(code --list-extensions 2>/dev/null); then
    report "FAILED" "$c_red" "extensions" "code --list-extensions"
    (( ++n_failed )); return 1
  fi
  have=(${(fL)listed})
  for ext in ${(f)"$(<$list)"}; do
    ext=${ext//[[:space:]]/}
    [[ -z $ext || $ext == \#* ]] && continue
    if (( ${have[(Ie)${(L)ext}]} )); then
      report "identical" "$c_dim" "extension $ext" "already installed"
      (( ++n_ext_present ))
    elif (( DRY )); then
      report "would create" "$c_yel" "extension $ext" "code --install-extension"
      (( ++n_ext_installed ))
    elif code --install-extension "$ext" >/dev/null 2>&1; then
      report "created" "$c_grn" "extension $ext" "installed"
      (( ++n_ext_installed ))
    else
      report "FAILED" "$c_red" "extension $ext" "code --install-extension $ext"
      (( ++n_failed ))
    fi
  done
  return 0
}

section_yazi() {
  # package.toml pins the plugins; post_install runs `ya pkg install` to
  # fetch them into ~/.config/yazi/plugins/ and renames the clipboard one.
  # The only plugin code in the repo is our own: plugins/last-commit.yazi.
  local before=$(( n_created + n_overwritten ))
  install_tree yazi "$XDG_CONFIG/yazi"
  (( n_created + n_overwritten > before )) && YAZI_CHANGED=1
  return 0
}

section_spaceship() {
  install_file spaceship/.spaceshiprc.zsh "$HOME/.spaceshiprc.zsh"
}

section_bat() {
  local before=$(( n_created + n_overwritten ))
  install_tree bat "$XDG_CONFIG/bat"
  (( n_created + n_overwritten > before )) && BAT_CHANGED=1
  return 0
}

section_kitty() {
  install_tree kitty "$XDG_CONFIG/kitty"
}

section_zsh() {
  install_file zsh/.zshenv "${ZDOTDIR:-$HOME}/.zshenv"
  install_file zsh/.zshrc "${ZDOTDIR:-$HOME}/.zshrc"
  # Catppuccin colours for zsh-syntax-highlighting; .zshrc sources it from ~/.zsh
  install_file zsh/catppuccin_mocha-zsh-syntax-highlighting.zsh \
    "$HOME/.zsh/catppuccin_mocha-zsh-syntax-highlighting.zsh"
}

section_git() {
  local rel=git/.gitconfig src=$DOTFILES/git/.gitconfig
  local entry key val cur verb past note out
  integer rc

  # The scripts that the longer aliases run. Not under $XDG_CONFIG: the aliases
  # in git/.gitconfig have this path in them.
  install_tree git/scripts "$HOME/.config/git/scripts"

  if [[ ! -f $src ]]; then
    report "MISSING" "$c_red" "$rel" "source not found in repo"
    (( ++n_missing )); return 1
  fi
  if (( ! $+commands[git] )); then
    report "FAILED" "$c_red" "$rel" "git is not installed (xcode-select --install)"
    (( ++n_failed )); return 1
  fi

  # -z: entries end in NUL, key and value are split by the first newline,
  # so values that span several lines survive intact
  out=$(git config -z -f "$src" --get-regexp '.'); rc=$?
  if (( rc == 1 )); then
    report "skip" "$c_dim" "$rel" "no settings in it"
    return 0
  elif (( rc )); then
    report "FAILED" "$c_red" "$rel" "git could not parse it"
    (( ++n_failed )); return 1
  fi

  for entry in ${(0)out}; do
    key=${entry%%$'\n'*}
    val=${entry#*$'\n'}

    cur=$(git config --global --get-all "$key"); rc=$?
    if (( rc > 1 )); then
      report "FAILED" "$c_red" "$key" "could not read the global git config"
      (( ++n_failed )); continue
    fi

    note="= ${val//$'\n'/\\n}"
    if (( rc == 0 )); then
      if [[ $cur == $val ]]; then
        report "identical" "$c_dim" "$key" "no change needed"
        (( ++n_identical )); continue
      fi
      if (( ! FORCE )); then
        report "skip" "$c_dim" "$key" "already set to: ${cur//$'\n'/\\n}"
        (( ++n_skipped )); continue
      fi
      note+=", was: ${cur//$'\n'/\\n}"
      verb=overwrite past=overwritten
    else
      verb=create past=created
    fi

    if (( DRY )); then
      report "would $verb" "$c_yel" "$key" "$note"
    elif git config --global --replace-all "$key" "$val"; then
      report "$past" "$c_grn" "$key" "$note"
    else
      report "FAILED" "$c_red" "$key" "git config --global failed"
      (( ++n_failed )); continue
    fi
    if [[ $verb == create ]]; then (( ++n_created )); else (( ++n_overwritten )); fi
  done
  return 0
}

section_claude() {
  local dir=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
  install_json claude/settings.json "$dir/settings.json"
  install_file claude/keybindings.json "$dir/keybindings.json"
  install_tree claude/themes "$dir/themes"
}

section_codex() {
  # Codex also writes to this file (trusted projects, dismissed notices):
  # -f replaces it, so copy anything you want to keep from the .bak file.
  install_file codex/config.toml "${CODEX_HOME:-$HOME/.codex}/config.toml"
}

# ------------------------------------------------------------ post install ---

# post_run <tool> <brew formula> <command ...>
# Runs a follow-up command, or says what it would run (-n) or what's missing.
post_run() {
  local tool=$1 formula=$2; shift 2
  section "post-install: $tool"
  if (( DRY )); then
    print -r -- "  ${c_yel}would run${c_off} $*"
  elif (( $+commands[$1] )); then
    if "$@" >/dev/null; then
      print -r -- "  ran $*"
    else
      print -r -- "  ${c_red}FAILED${c_off} $*"
      (( ++n_failed ))
    fi
  else
    print -r -- "  ${c_dim}$tool is not installed (brew install $formula), then run: ./install.zsh -p $tool${c_off}"
  fi
}

# yazi_rename_plugin <name ya pkg gives it> <name keymap.toml uses>
# ya pkg always names a plugin after its repo, there is no way to ask for
# another name. So after it has fetched the plugin, move the folder. The next
# `ya pkg install` fetches it again under the repo's name and it is moved again.
yazi_rename_plugin() {
  local dir=$XDG_CONFIG/yazi/plugins from=$1.yazi to=$2.yazi
  if (( DRY )); then
    print -r -- "  ${c_yel}would rename${c_off} plugins/$from to plugins/$to"
    return 0
  fi
  # nothing was fetched: ya is missing or failed, and post_run has said so
  [[ -d $dir/$from ]] || return 0
  if rm -rf -- "$dir/$to" && mv -- "$dir/$from" "$dir/$to"; then
    print -r -- "  renamed plugins/$from to plugins/$to"
  else
    print -r -- "  ${c_red}FAILED${c_off} rename plugins/$from to plugins/$to"
    (( ++n_failed ))
  fi
}

post_install() {
  # yazi fetches the plugins pinned in package.toml. XYenon/clipboard arrives
  # as plugins/clipboard.yazi, but yazi has a built-in plugin called
  # `clipboard` and warns when a custom one uses that name, so it is renamed.
  if (( YAZI_CHANGED )); then
    post_run yazi yazi ya pkg install
    yazi_rename_plugin clipboard xyenon-clipboard
  fi
  # bat only sees new themes after its cache is rebuilt
  (( BAT_CHANGED )) && post_run bat bat bat cache --build
  return 0
}

# -------------------------------------------------------------------- main ---

if [[ $OSTYPE != darwin* ]]; then
  print -u2 -r -- "install.zsh is macOS-only (this system: $OSTYPE)."
  exit 1
fi

while (( $# )); do
  case $1 in
    -n|--dry-run) DRY=1 ;;
    -f|--force)   FORCE=1 ;;
    -p|--post-install) POST_ONLY=1 ;;
    -h|--help)    usage; exit 0 ;;
    --list)       print -l -- $SECTIONS; exit 0 ;;
    -*)           print -u2 -r -- "unknown option: $1"; usage >&2; exit 2 ;;
    *)
      if (( ${SECTIONS[(Ie)$1]} )); then
        SELECTED+=($1)
      else
        print -u2 -r -- "unknown section: $1 (available: $SECTIONS)"; exit 2
      fi ;;
  esac
  shift
done

# Under `sudo` HOME may still be your home: everything would be written there
# owned by root. Refuse rather than leave files you can't edit.
if [[ ! -O $HOME ]]; then
  print -u2 -r -- "refusing to run: \$HOME ($HOME) is not owned by $USERNAME."
  print -u2 -r -- "Are you using sudo? Run this as your normal user."
  exit 1
fi

(( ${#SELECTED} )) || SELECTED=($SECTIONS)

if (( POST_ONLY && FORCE )); then
  print -u2 -r -- "-f has no effect with -p (post-install steps don't overwrite anything)"; exit 2
fi

if (( POST_ONLY )); then
  (( ${SELECTED[(Ie)yazi]} )) && YAZI_CHANGED=1
  (( ${SELECTED[(Ie)bat]} ))  && BAT_CHANGED=1
  (( ${SELECTED[(Ie)vscode]} )) && VSCODE_POST=1
  if (( ! YAZI_CHANGED && ! BAT_CHANGED && ! VSCODE_POST )); then
    print -u2 -r -- "-p only knows yazi, bat and vscode"; exit 2
  fi
  (( DRY )) && print -r -- "${c_bld}mode${c_off}: dry run, post-install only"
  if (( VSCODE_POST )); then
    section "post-install: vscode extensions"
    install_extensions visual-studio-code/extensions.txt
  fi
  post_install
  (( n_missing + n_failed == 0 )); exit
fi

mode="normal (copy only missing files)"
(( FORCE )) && mode="force (overwrite everything, back up files that differ)"
(( DRY ))   && mode="dry run, $mode - nothing will be changed"
print -r -- "${c_bld}dotfiles${c_off}: $DOTFILES"
print -r -- "${c_bld}target${c_off}:   $HOME"
print -r -- "${c_bld}mode${c_off}:     $mode"

for s in $SELECTED; do
  section $s
  section_$s
done

post_install

print -- "\n${c_bld}summary${c_off}: created=$n_created overwritten=$n_overwritten identical=$n_identical skipped=$n_skipped missing=$n_missing failed=$n_failed"
(( n_ext_installed + n_ext_present )) &&
  print -- "${c_bld}vscode extensions${c_off}: installed=$n_ext_installed already=$n_ext_present"
(( DRY )) && print -r -- "${c_dim}(dry run: created/overwritten/installed are what a real run would do)${c_off}"

# What a script can't do: reload the terminal that started it, or create a
# macOS shortcut and give it a key.
# KEEP IN SYNC: this is a copy of the "3. Post install" section in README.md.
print -- "\n${c_bld}post install${c_off}:"
cat <<'EOF'
A few things are left to do by hand.

1. Toogle kitty with ⌥⌘` (option+command+backtick, the ~ key):
- in the Shortcuts app (macos built-in app), create a shortcut named "Open kitty" with one action: Open App, set to kitty
- open its details (info button), click "Add Keyboard Shortcut" and press ⌥⌘`
(hiding kitty with the ⌥⌘` combination is configured in kitty.conf)

2. Restart your terminal to load the new config.
EOF

(( n_missing + n_failed == 0 ))
