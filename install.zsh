#!/usr/bin/env zsh
#
# install.zsh - copy dotfiles from this repo to their places on this Mac.
#
# macOS only. It copies, it does not link, and it is safe to re-run.
#
# Usage:
#   ./install.zsh [-n] [-f] [section ...]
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
#
# Sections and where they go (all run when none is given):
#   micro      ~/.config/micro/
#   vscode     ~/Library/Application Support/Code/User/settings.json
#   yazi       ~/.config/yazi/
#   spaceship  ~/.spaceshiprc.zsh
#   bat        ~/.config/bat/ (rebuilds the bat cache if anything was copied)
#   kitty      ~/.config/kitty/
#   zsh        ~/.zshenv, ~/.zshrc and ~/.zsh/catppuccin_mocha-zsh-syntax-highlighting.zsh
#   git        settings (aliases, push, ...) in your global git config
#   claude     ~/.claude/ (settings.json, keybindings.json, themes/)
#   codex      ~/.codex/config.toml
# ~/.config means $XDG_CONFIG_HOME when set, ~/.zshenv and ~/.zshrc move to $ZDOTDIR and
# ~/.claude to $CLAUDE_CONFIG_DIR and ~/.codex to $CODEX_HOME when those are set.
#
# Git settings:
#   Every setting in git/.gitconfig ([alias], [push], any other section) is
#   set with git config --global, one by one. By default only settings you
#   don't have yet are added; -f also overwrites ones whose value differs
#   (no backup file, the output shows the old value). Nothing else in your
#   global config is touched.
#
# Claude settings:
#   An existing ~/.claude/settings.json is merged with claude/settings.json
#   (needs jq) instead of replaced, so settings that only this Mac has stay.
#   By default only the repo settings you don't have yet are added; -f also
#   overwrites ones whose value differs. The old file is backed up first.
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
typeset -a SELECTED

# counters
integer n_created=0 n_overwritten=0 n_identical=0 n_skipped=0
integer n_missing=0 n_failed=0
integer BAT_CHANGED=0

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
  install_file visual-studio-code/settings.json \
    "$HOME/Library/Application Support/Code/User/settings.json"
}

section_yazi() {
  # package.toml pins the packages; run `ya pkg install` afterwards if you
  # want yazi to fetch any that aren't vendored in plugins/.
  install_tree yazi "$XDG_CONFIG/yazi"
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

post_install() {
  # bat only sees new themes after its cache is rebuilt
  (( BAT_CHANGED )) || return 0
  section "post-install: bat"
  if (( DRY )); then
    print "  ${c_yel}would run${c_off} bat cache --build"
  elif (( $+commands[bat] )); then
    if bat cache --build >/dev/null; then
      print "  rebuilt bat cache"
    else
      print "  ${c_red}FAILED${c_off} bat cache --build"
      (( ++n_failed ))
    fi
  else
    print "  ${c_dim}bat is not installed (brew install bat), then run: bat cache --build${c_off}"
  fi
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
(( DRY )) && print -r -- "${c_dim}(dry run: created/overwritten are what a real run would do)${c_off}"

# not installed by this script, just pointed out
print -- "\n${c_bld}also available${c_off} (not run by install.zsh):"
print -r -- "  ${DOTFILES/#$HOME/~}/scripts/clone-with-key/clone-with-key.sh"
print -r -- "  ${c_dim}gives one repo its own Touch ID-protected SSH key (Secure Enclave), for use as a deploy key.${c_off}"
print -r -- "  ${c_dim}run it with --help for usage.${c_off}"

(( n_missing + n_failed == 0 ))
