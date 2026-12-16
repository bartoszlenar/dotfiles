#!/bin/bash
# clone-with-key.sh — give one local git repo its own Touch ID–protected SSH key
# in the Secure Enclave, to be registered as a deploy key on the git host.
#
# Usage:
#   ./clone-with-key.sh --local <path> --remote <url> --publicKeyOutput <path> [--force]
#
# Examples:
#   ./clone-with-key.sh --local ~/code/myrepo \
#     --remote git@github.com:owner/myrepo.git \
#     --publicKeyOutput ~/Desktop
#
#   ./clone-with-key.sh --force --local ~/code/tool \
#     --remote ssh://git@git.example.com:2222/team/tool.git \
#     --publicKeyOutput /Users/Shared/keys/tool.pub
#
# --local <path>            Existing repo: re-pointed and tested with a read-only `git ls-remote`.
#                           Missing or empty folder: the remote is cloned into it.
# --remote <url>            Any SSH remote: user@host:path or ssh://user@host[:port]/path.
#                           Use the real host name; ~/.ssh/config aliases are not used.
#                           HTTPS remotes don't use SSH keys and are refused.
# --publicKeyOutput <path>  Where to write the public key. A folder gets <id>.pub inside it.
# --force                   Replace this repo's existing key. The new key is created first
#                           (proving Touch ID works), then the old one is deleted. There is
#                           no rollback after that; if a later step fails, rerun with --force.
#
# All three value options are required; there are no defaults. Both `--opt value` and
# `--opt=value` work.
#
# The key is attached to the repo through core.sshCommand in .git/config, so ~/.ssh/config
# is not touched and other repos are unaffected. Keys live in ~/.ssh/repo-keys/<id>/.
# "This repo's existing key" means any key found in: this path's key folder, the folder
# named in the repo's core.sshCommand, or the folder of an older gh-<name> alias setup.
#
# Run it in your own logged-in desktop session (not over ssh or sudo), where Touch ID works.
# Needs macOS 26+.

set -euo pipefail

# ================================================================ arguments
usage() {
  cat >&2 <<'EOF'
usage: clone-with-key.sh --local <path> --remote <url> --publicKeyOutput <path> [--force]

  --local <path>            local repo folder (existing repo, or missing/empty folder to clone into)
  --remote <url>            SSH remote with the real host name, e.g. git@github.com:owner/repo.git
  --publicKeyOutput <path>  file, or folder, for the public key
  --force                   replace this repo's existing key (new key first, then old one deleted)
EOF
  exit "${1:-1}"
}
arg_error() { echo "Error: $*" >&2; echo >&2; usage 1; }

FORCE=0
REPO_PATH_IN=""
REMOTE=""
PUB_OUT_IN=""

set_opt() {   # set_opt <option> <value>
  local opt="$1" val="$2"
  [ -n "$val" ] || arg_error "$opt needs a value"
  case "$val" in "~") val="$HOME" ;; "~/"*) val="$HOME/${val#\~/}" ;; esac
  case "$opt" in
    --local)           [ -z "$REPO_PATH_IN" ] || arg_error "--local given twice"; REPO_PATH_IN="$val" ;;
    --remote)          [ -z "$REMOTE" ]       || arg_error "--remote given twice"; REMOTE="$val" ;;
    --publicKeyOutput) [ -z "$PUB_OUT_IN" ]   || arg_error "--publicKeyOutput given twice"; PUB_OUT_IN="$val" ;;
  esac
}

while [ $# -gt 0 ]; do
  case "$1" in
    --force)
      FORCE=1; shift ;;
    --local|--remote|--publicKeyOutput)
      if [ $# -lt 2 ] || [[ "$2" == --* ]]; then arg_error "$1 needs a value"; fi
      set_opt "$1" "$2"; shift 2 ;;
    --local=*|--remote=*|--publicKeyOutput=*)
      set_opt "${1%%=*}" "${1#*=}"; shift ;;
    -h|--help)
      usage 0 ;;
    *)
      arg_error "unexpected argument: $1" ;;
  esac
done

MISSING=""
[ -n "$REPO_PATH_IN" ] || MISSING="$MISSING --local"
[ -n "$REMOTE" ]       || MISSING="$MISSING --remote"
[ -n "$PUB_OUT_IN" ]   || MISSING="$MISSING --publicKeyOutput"
[ -z "$MISSING" ] || arg_error "missing:$MISSING"

# ================================================================ constants and helpers
PROVIDER="/usr/lib/ssh-keychain.dylib"
SSH_BIN="/usr/bin/ssh"              # Apple's OpenSSH build; the Secure Enclave provider ships with it
KEYGEN_BIN="/usr/bin/ssh-keygen"
KEYSCAN_BIN="/usr/bin/ssh-keyscan"
KNOWN_HOSTS="$HOME/.ssh/known_hosts"
KEYS_ROOT="$HOME/.ssh/repo-keys"
NL=$'\n'

# GitHub's published host keys:
# https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints
GITHUB_HOST_KEYS='github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl
github.com ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBEmKSENjQEezOmxkZMy7opKgwFB9nkt5YRrYMjNuG5N87uRgg6CLrbo5wAdT/y6v0mKV0U2w0WZ2YB/++Tpockg='

die()  { echo "Error: $*" >&2; exit 1; }
step() { printf '\n==> %s\n' "$*"; }
ask()  { local a; read -r -p "$1 [y/N] " a; [ "$a" = "y" ] || [ "$a" = "Y" ]; }

hex_for_label() { sc_auth list-ctk-identities | awk -v l="$1" '$4 == l {print $2}'; }
fp_for_label()  { sc_auth list-ctk-identities -t ssh | awk -v l="$1" '$4 == l {print $2}'; }
label_for_fp()  { sc_auth list-ctk-identities -t ssh | awk -v f="$1" '$2 == f {print $4}'; }

# The ssh command git uses for this repo: only this key, no ~/.ssh/config, no agent,
# no connection reuse, strict host key checking.
ssh_command_for() {
  printf '%s -F /dev/null -i %s -o IdentitiesOnly=yes -o IdentityAgent=none -o SecurityKeyProvider=%s -o StrictHostKeyChecking=yes -o UserKnownHostsFile=%s -o ControlMaster=no -o ControlPath=none -o ForwardAgent=no' \
    "$SSH_BIN" "$(printf '%q' "$1")" "$PROVIDER" "$(printf '%q' "$KNOWN_HOSTS")"
}

# Fingerprint of the key reference in a folder (key.pub, else key). Empty if none.
fp_for_dir() {
  local dir="$1" ref fp
  if [ -f "$dir/key.pub" ]; then ref="$dir/key.pub"
  elif [ -f "$dir/key" ]; then ref="$dir/key"
  else return 0
  fi
  fp="$("$KEYGEN_BIN" -lf "$ref" | awk '{print $2}')" || die "cannot read a fingerprint from $ref"
  [[ "$fp" =~ ^SHA256:[A-Za-z0-9+/]+$ ]] || die "unexpected fingerprint in $ref"
  printf '%s' "$fp"
}

NEW_LABEL=""
INSTALLED=0
OLD_DELETED=0
TMP_DIR=""
on_exit() {
  local status=$?
  [ -n "$TMP_DIR" ] && rm -rf "$TMP_DIR"
  if [ "$status" -ne 0 ] && [ "$INSTALLED" -eq 0 ] && [ -n "$NEW_LABEL" ]; then
    local hex
    hex="$(hex_for_label "$NEW_LABEL" 2>/dev/null || true)"
    [ -n "$hex" ] && sc_auth delete-ctk-identity -h "$hex" >/dev/null 2>&1 || true
    if [ "$OLD_DELETED" -eq 1 ]; then
      echo "Setup did not finish and the old key is already deleted. Rerun with --force." >&2
    elif [ -n "$hex" ]; then
      echo "Setup did not finish. The new key was removed; the repo and any old key are unchanged." >&2
    else
      echo "Setup did not finish. The repo and any old key are unchanged." >&2
    fi
  fi
}
trap on_exit EXIT

# ================================================================ environment
MACOS_MAJOR="$(sw_vers -productVersion | cut -d. -f1)"
[ "$MACOS_MAJOR" -ge 26 ] || die "macOS 26 (Tahoe) or later is needed; you have $(sw_vers -productVersion)"
command -v sc_auth >/dev/null || die "sc_auth not found"
[ -e "$PROVIDER" ] || die "$PROVIDER not found"
for b in "$SSH_BIN" "$KEYGEN_BIN" "$KEYSCAN_BIN"; do [ -x "$b" ] || die "$b not found"; done

CONSOLE_USER="$(stat -f %Su /dev/console)"
if [ "$CONSOLE_USER" != "$USER" ] || [ -n "${SSH_CONNECTION:-}" ]; then
  die "run this in $USER's own desktop session (currently in front: $CONSOLE_USER).
Touch ID and the Secure Enclave key aren't reachable from sudo, ssh or VS Code Remote SSH."
fi

# ================================================================ remote
case "$REMOTE" in
  ssh://*) ;;
  *://*) die "'$REMOTE' is not an SSH remote. Use git@host:path or ssh://git@host[:port]/path" ;;
esac
RE_URL='^ssh://([^@/]+@)?([^:/]+)(:([0-9]+))?/(.+)$'
RE_SCP='^([^@/:]+@)?([^:/]+):(.+)$'
if [[ "$REMOTE" =~ $RE_URL ]]; then
  HOST="${BASH_REMATCH[2]}"; PORT="${BASH_REMATCH[4]:-22}"; RPATH="${BASH_REMATCH[5]}"
elif [[ "$REMOTE" =~ $RE_SCP ]]; then
  HOST="${BASH_REMATCH[2]}"; PORT=22; RPATH="${BASH_REMATCH[3]}"
else
  die "can't parse '$REMOTE'. Use git@host:path or ssh://git@host[:port]/path"
fi
RPATH="${RPATH#/}"; RPATH="${RPATH%.git}"
if [ "$PORT" = "22" ]; then KH_NAME="$HOST"; else KH_NAME="[$HOST]:$PORT"; fi

# A url.<base>.insteadOf rule in git config could silently turn this into HTTPS (or another
# host), and then the key would never be used.
EFFECTIVE_REMOTE="$(git ls-remote --get-url "$REMOTE" 2>/dev/null || printf '%s' "$REMOTE")"
[ "$EFFECTIVE_REMOTE" = "$REMOTE" ] || die "git rewrites '$REMOTE' to '$EFFECTIVE_REMOTE'
(a url...insteadOf rule in your git config), so this key would not be used. Remove the rule."

# ================================================================ local repo
mkdir -p "$(dirname "$REPO_PATH_IN")"
REPO_PATH="$(cd "$(dirname "$REPO_PATH_IN")" && pwd -P)/$(basename "$REPO_PATH_IN")"
REPO_EXISTS=0
if [ -e "$REPO_PATH" ] && [ ! -d "$REPO_PATH" ]; then
  die "$REPO_PATH is a file"
elif [ -d "$REPO_PATH" ] && [ -n "$(ls -A "$REPO_PATH")" ]; then
  [ "$(git -C "$REPO_PATH" rev-parse --show-toplevel 2>/dev/null || true)" = "$REPO_PATH" ] \
    || die "$REPO_PATH is not empty and is not the top folder of a git repository"
  REPO_EXISTS=1
fi

BASE="$(basename "$REPO_PATH" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9\n-' '-')"
ID="${BASE}-$(printf '%s' "$REPO_PATH" | shasum -a 256 | cut -c1-8)"
KEY_DIR="$KEYS_ROOT/$ID"
KEY_FILE="$KEY_DIR/key"

# ---------------------------------------------------------------- origin (decided before any change)
ORIGIN_ACTION="none"     # none | add | set
CURRENT_ORIGIN=""
LEGACY_NAME=""
if [ "$REPO_EXISTS" -eq 1 ]; then
  CURRENT_ORIGIN="$(git -C "$REPO_PATH" remote get-url origin 2>/dev/null || true)"
  LEGACY_RE='^git@gh-([a-z0-9][a-z0-9-]*):(.+)$'
  if [ -z "$CURRENT_ORIGIN" ]; then
    ORIGIN_ACTION="add"
  elif [ "$CURRENT_ORIGIN" != "$REMOTE" ]; then
    if [[ "$CURRENT_ORIGIN" =~ $LEGACY_RE ]]; then
      LEGACY_NAME="${BASH_REMATCH[1]}"
      echo "origin uses the old alias setup ($CURRENT_ORIGIN); it will be changed to $REMOTE."
      ORIGIN_ACTION="set"
    else
      echo "origin is currently: $CURRENT_ORIGIN"
      ask "Change origin to $REMOTE?" || die "origin left unchanged; nothing was done.
Rerun with --remote matching origin if that's the right remote."
      ORIGIN_ACTION="set"
    fi
  fi
fi

# ---------------------------------------------------------------- existing keys for this repo
OLD_DIRS=""   # newline-separated folders holding a key for this repo
add_old_dir() {
  local d="$1"
  [ -f "$d/key.pub" ] || [ -f "$d/key" ] || return 0
  case "$NL$OLD_DIRS$NL" in *"$NL$d$NL"*) return 0 ;; esac
  OLD_DIRS="${OLD_DIRS:+$OLD_DIRS$NL}$d"
}

add_old_dir "$KEY_DIR"
if [ "$REPO_EXISTS" -eq 1 ]; then
  CONFIGURED_CMD="$(git -C "$REPO_PATH" config --local --get core.sshCommand 2>/dev/null || true)"
  RE_KEYARG=' -i ([^ ]+) '
  if [[ "$CONFIGURED_CMD" =~ $RE_KEYARG ]]; then
    case "${BASH_REMATCH[1]}" in
      "$KEYS_ROOT"/*) add_old_dir "$(dirname "${BASH_REMATCH[1]}")" ;;
    esac
  fi
fi
[ -n "$LEGACY_NAME" ] && add_old_dir "$KEYS_ROOT/$LEGACY_NAME"

OLD_FPS=""    # space-separated fingerprints
while IFS= read -r d; do
  [ -n "$d" ] || continue
  fp="$(fp_for_dir "$d")" || exit 1
  [ -n "$fp" ] || continue
  case " $OLD_FPS " in *" $fp "*) ;; *) OLD_FPS="${OLD_FPS:+$OLD_FPS }$fp" ;; esac
done <<< "$OLD_DIRS"

if [ -n "$OLD_FPS" ] && [ "$FORCE" -ne 1 ]; then
  die "this repo already has a key ($OLD_FPS). Add --force to replace it."
fi

# ================================================================ public key output
if [ -d "$PUB_OUT_IN" ]; then
  PUB_OUT="${PUB_OUT_IN%/}/$ID.pub"
else
  mkdir -p "$(dirname "$PUB_OUT_IN")"
  PUB_OUT="$PUB_OUT_IN"
fi

echo "Repo:        $REPO_PATH ($([ "$REPO_EXISTS" -eq 1 ] && echo existing || echo 'will be cloned'))"
echo "Remote:      $REMOTE (host $HOST, port $PORT)"
echo "Key:         $([ -n "$OLD_FPS" ] && echo "replacing $OLD_FPS" || echo new) -> $KEY_DIR"
echo "Public key:  $PUB_OUT"

# ================================================================ host key
mkdir -p "$HOME/.ssh"; chmod 700 "$HOME/.ssh"
touch "$KNOWN_HOSTS"
if ! "$KEYGEN_BIN" -F "$KH_NAME" -f "$KNOWN_HOSTS" >/dev/null; then
  if [ "$HOST" = "github.com" ] && [ "$PORT" = "22" ]; then
    printf '%s\n' "$GITHUB_HOST_KEYS" >> "$KNOWN_HOSTS"
    echo "Added GitHub's published host keys to $KNOWN_HOSTS"
  else
    step "First connection to $KH_NAME: verify its host key"
    SCAN="$(mktemp)"
    "$KEYSCAN_BIN" -p "$PORT" -t ed25519,ecdsa,rsa "$HOST" 2>/dev/null > "$SCAN" || true
    [ -s "$SCAN" ] || { rm -f "$SCAN"; die "could not get a host key from $HOST:$PORT.
Use the real host name; aliases from ~/.ssh/config are not used by this setup."; }
    "$KEYGEN_BIN" -lf "$SCAN"
    echo "Compare these with the fingerprints the host publishes (its docs or admin)."
    if ask "Do they match?"; then
      cat "$SCAN" >> "$KNOWN_HOSTS"; rm -f "$SCAN"
    else
      rm -f "$SCAN"; die "host key not trusted"
    fi
  fi
fi

# ================================================================ 1. create the new key
NEW_LABEL="repo-${ID}-$(date +%Y%m%d%H%M%S)"
step "Creating Secure Enclave key '$NEW_LABEL' (confirm with Touch ID)"
sc_auth create-ctk-identity -l "$NEW_LABEL" -k p-256-ne -t bio || true
NEW_FP="$(fp_for_label "$NEW_LABEL")"
[ -n "$NEW_FP" ] || die "the key was not created (see the error above). If it mentions
LocalAuthentication or 'bio', Touch ID isn't available to $USER right now: check System
Settings > Touch ID & Password, or log out of this account and log back in with its password."
echo "Fingerprint: $NEW_FP"

# ================================================================ 2. delete the old key(s) (--force)
# Only after the new key exists, so a Touch ID failure can't leave the repo keyless.
# Old reference files stay until installation, so a failed run can be finished with --force.
if [ -n "$OLD_FPS" ]; then
  step "Deleting the previous Secure Enclave key(s)"
  for fp in $OLD_FPS; do
    [ "$fp" != "$NEW_FP" ] || continue
    OLD_LABEL="$(label_for_fp "$fp")"
    if [ -z "$OLD_LABEL" ]; then
      echo "Old key $fp is already absent from the Secure Enclave."
      continue
    fi
    OLD_HEX="$(hex_for_label "$OLD_LABEL")"
    [[ "$OLD_HEX" =~ ^[[:xdigit:]]+$ ]] || die "cannot uniquely identify $OLD_LABEL for deletion"
    OLD_DELETED=1
    sc_auth delete-ctk-identity -h "$OLD_HEX" || die "could not delete $OLD_LABEL ($fp)"
    [ -z "$(label_for_fp "$fp")" ] || die "old key $fp still exists after deletion"
    echo "Deleted $OLD_LABEL ($fp)."
  done
fi

# ================================================================ 3. export the reference file
step "Exporting the SSH reference file"
echo "If asked for a PIN, press Enter. If asked to overwrite a file, answer y."
TMP_DIR="$(mktemp -d)"
( cd "$TMP_DIR" && "$KEYGEN_BIN" -w "$PROVIDER" -K -N "" )

NEW_KEY=""
shopt -s nullglob
for pub in "$TMP_DIR"/*.pub; do
  if [ "$("$KEYGEN_BIN" -lf "$pub" | awk '{print $2}')" = "$NEW_FP" ]; then
    NEW_KEY="${pub%.pub}"
    break
  fi
done
shopt -u nullglob
[ -n "$NEW_KEY" ] || die "the exported files don't include the new key. macOS may have
exported only one of several keys. Update macOS, or use the Secretive app instead."

# ================================================================ 4. hand off the public key
cp "$NEW_KEY.pub" "$PUB_OUT"
chmod 644 "$PUB_OUT"

step "Register the public key on $HOST (as a user who can manage the repository's settings)"
echo "Public key (saved to $PUB_OUT):"
echo
cat "$PUB_OUT"
echo
echo "  1. Copy it:  pbcopy < $PUB_OUT"
case "$HOST" in
  github.com) echo "  2. Open:     https://github.com/$RPATH/settings/keys/new"
              echo "     Paste it, tick \"Allow write access\", click \"Add key\"." ;;
  gitlab.com) echo "  2. Open:     https://gitlab.com/$RPATH/-/settings/repository  (Deploy keys)"
              echo "     Paste it, tick \"Grant write permissions\", click \"Add key\"." ;;
  *)          echo "  2. In the repository's settings on $HOST, add it as a deploy key"
              echo "     (sometimes called access key) with write access." ;;
esac
echo "     Title: $NEW_LABEL. The host should show the fingerprint $NEW_FP"
if [ -n "$OLD_FPS" ]; then
  echo "  3. Delete the old key(s) from the same page: $OLD_FPS"
fi
echo

# ================================================================ 5. test the new key alone
NEW_CMD="$(ssh_command_for "$NEW_KEY")"
while true; do
  read -r -p "Press Enter when the key is added (q to quit): " answer
  [ "$answer" = "q" ] && die "stopped before installing the new key"
  echo "Testing read access with the new key (confirm with Touch ID)..."
  if output="$(GIT_SSH_COMMAND="$NEW_CMD" git ls-remote --heads "$REMOTE" 2>&1)"; then
    echo "The new key works."
    break
  fi
  echo "Not working yet:"
  echo "$output"
done

# ================================================================ 6. install the key
step "Installing the key in $KEY_DIR"
mkdir -p "$KEY_DIR"
chmod 700 "$KEYS_ROOT" "$KEY_DIR"
mv -f "$NEW_KEY" "$KEY_FILE"
mv -f "$NEW_KEY.pub" "$KEY_FILE.pub"
chmod 600 "$KEY_FILE"
chmod 644 "$KEY_FILE.pub"
printf 'label=%s\nrepo=%s\nremote=%s\n' "$NEW_LABEL" "$REPO_PATH" "$REMOTE" > "$KEY_DIR/info"
INSTALLED=1
FINAL_CMD="$(ssh_command_for "$KEY_FILE")"

# ================================================================ 7. configure or clone the repo
if [ "$REPO_EXISTS" -eq 1 ]; then
  step "Configuring $REPO_PATH"
  case "$ORIGIN_ACTION" in
    add) git -C "$REPO_PATH" remote add origin "$REMOTE"; echo "Added origin $REMOTE" ;;
    set) git -C "$REPO_PATH" remote set-url origin "$REMOTE"; echo "Set origin to $REMOTE" ;;
  esac
  git -C "$REPO_PATH" config --local core.sshCommand "$FINAL_CMD"
  echo "Checking with git ls-remote (read-only; confirm with Touch ID)..."
  git -C "$REPO_PATH" ls-remote --heads origin >/dev/null
  echo "Works. Only origin and core.sshCommand were changed in the repo."
else
  step "Cloning $REMOTE into $REPO_PATH (confirm with Touch ID)"
  git clone -c core.sshCommand="$FINAL_CMD" "$REMOTE" "$REPO_PATH"
fi

# ================================================================ 8. clean up old key folders
while IFS= read -r d; do
  [ -n "$d" ] && [ "$d" != "$KEY_DIR" ] || continue
  rm -f "$d/key" "$d/key.pub" "$d/info"
  rmdir "$d" 2>/dev/null || true
done <<< "$OLD_DIRS"

step "Done"
cat <<EOF
Repo:   $REPO_PATH
Key:    $NEW_LABEL ($NEW_FP), in $KEY_DIR

Fetch, pull and push ask for Touch ID; run them in this account's desktop session.
EOF
if [ -n "$OLD_FPS" ]; then
  echo
  echo "If you haven't yet, delete the old deploy key(s) on $HOST: $OLD_FPS"
fi
if [ -n "$LEGACY_NAME" ]; then
  echo "The old 'Host gh-$LEGACY_NAME' block in ~/.ssh/config is no longer used; you can delete it."
fi
cat <<EOF

To remove this key later:
  1. Delete it on $HOST (fingerprint $NEW_FP).
  2. sc_auth delete-ctk-identity -h \$(sc_auth list-ctk-identities | awk '\$4=="$NEW_LABEL"{print \$2}')
  3. rm -r "$KEY_DIR" && git -C "$REPO_PATH" config --local --unset core.sshCommand
EOF
