#!/usr/bin/env bash
# Bring ~/.sbxenv.yaml up to date with this repo and keep the options set in
# it.
#
#   sbxenv-update.sh
#
# It three-way merges ~/.sbxenv.yaml, the version it was installed from (the
# base) and the new version, after setting the kit pins in the first two to the
# new values. It shows the diff and asks before it writes.
#
# If ~/.sbxenv.yaml names kits/config by local path, the new version is that
# checkout's sbxenv.example.yaml, so run `git pull` there first. Otherwise it
# is sbxenv.remote.yaml, downloaded from GitHub.
#
# Files in ~/.local/state/sbxenv:
#   base.yaml            the base, recorded at install and after each update
#   backup-<time>.yaml   ~/.sbxenv.yaml as it was before an update
#   pending.yaml         a new version that has to be merged by hand
#
# Requires git and curl; runs under macOS's bash 3.2.
set -euo pipefail

readonly SCRIPT_NAME=sbxenv-update
readonly REMOTE_URL=https://raw.githubusercontent.com/tho/sbxenv/main/sbxenv.remote.yaml
readonly host_file="$HOME/.sbxenv.yaml"
readonly state="$HOME/.local/state/sbxenv"
readonly base="$state/base.yaml"
readonly pending="$state/pending.yaml"

# Prints "$SCRIPT_NAME: <args>" to stderr and exits 1.
die() {
  printf '%s: %s\n' "$SCRIPT_NAME" "$*" >&2
  exit 1
}

# Prints each directory whose kits/config the env file $1 uses by local path.
# Commented-out lines don't count.
checkouts_in() {
  awk '
    /^[ \t]*(-[ \t]+)?(source:[ \t]*)?["\047]?\/.*\/kits\/config\/?["\047]?[ \t]*(#.*)?$/ {
      sub(/^[ \t]*(-[ \t]+)?(source:[ \t]*)?["\047]?/, "")
      sub(/\/kits\/config\/?["\047]?[ \t]*(#.*)?$/, "")
      print
    }
  ' "$1"
}

# Prints the checkout that ~/.sbxenv.yaml was installed from, or nothing if it
# was installed from GitHub.
find_checkout() {
  local dir dirs
  if grep -q '^[^#]*github\.com/tho/sbxenv\.git#.*dir=kits/config' "$tmp/host"; then
    return
  fi
  # The host can have a kit of its own in a directory with the same name.
  dirs=$(checkouts_in "$tmp/host")
  while IFS= read -r dir; do
    if [[ -f $dir/sbxenv.example.yaml ]]; then
      printf '%s\n' "$dir"
      return
    fi
  done <<<"$dirs"
  # The kit was removed from the host's file, or the checkout is gone.
  [[ ! -f $base ]] || dirs=$(checkouts_in "$base")
  head -n 1 <<<"$dirs"
}

# Prints the new version for a file installed from the checkout $1, or from
# GitHub if $1 is empty.
new_version() {
  if [[ -z $1 ]]; then
    curl -fsSL "$REMOTE_URL"
    return
  fi
  # Like the sed command in the README, but safe for any path.
  CHECKOUT=$1 awk '
    BEGIN { from = "/path/to/sbxenv" }
    i = index($0, from) {
      $0 = substr($0, 1, i - 1) ENVIRON["CHECKOUT"] substr($0, i + length(from))
    }
    { print }
  ' "$1/sbxenv.example.yaml"
}

# Prints the env file $2 with its docker.io/sbx/* tags and its kits/config
# ref= set to the values in $1, in comments too. Leaves kits that $1 doesn't
# have alone, and tags followed by a digest, which wouldn't match a new tag.
set_pins() {
  awk '
    BEGIN {
      kit = "docker\\.io/sbx/[a-z0-9._-]+:[A-Za-z0-9_.-]+"
      ref = "github\\.com/tho/sbxenv\\.git#ref=[^& \t]*&dir=kits/config"
    }
    {
      out = ""
      rest = $0
      while (match(rest, kit "|" ref)) {
        pin = substr(rest, RSTART, RLENGTH)
        out = out substr(rest, 1, RSTART - 1)
        rest = substr(rest, RSTART + RLENGTH)
        name = pin
        sub(/[:=].*/, "", name)
        if (FILENAME == ARGV[1]) {
          if (!(name in pins)) pins[name] = pin
        } else if (name in pins && rest !~ /^@/) {
          pin = pins[name]
        }
        out = out pin
      }
      if (FILENAME != ARGV[1]) print out rest
    }
  ' "$1" "$2"
}

# Keeps the new version, prints how to finish without this script and exits 1.
finish_by_hand() {
  mkdir -p -- "$state"
  cp -- "$tmp/new" "$pending"
  {
    echo
    echo "$SCRIPT_NAME: $1; $host_file is unchanged"
    echo
    echo "To finish by hand:"
    echo "1. Edit $host_file: copy in the changes you want from"
    echo "   $pending"
    echo "   Don't edit that file. It must stay as published, without your options,"
    echo "   or the next update takes your options for old defaults and removes them."
    echo "2. Record it as the base for the next update:"
    printf '  mv %q %q\n' "$pending" "$base"
  } >&2
  exit 1
}

# Makes the new version the base for the next update.
record_base() {
  mkdir -p -- "$state"
  cp -- "$tmp/new" "$base"
  rm -f -- "$pending"
}

[[ $# -eq 0 ]] || die "takes no arguments; see the comment at the top of the script"
# A git that can't start would look like a merge conflict below.
git --version >/dev/null || die "git doesn't work; nothing was changed"
[[ -f $host_file ]] || die "no $host_file; install it first (see the README)"

tmp=$(mktemp -d)
readonly tmp
trap 'rm -rf -- "$tmp"' EXIT
cp -- "$host_file" "$tmp/host"

checkout=$(find_checkout)
readonly checkout
source=$REMOTE_URL
[[ -z $checkout ]] || source=$checkout/sbxenv.example.yaml
readonly source
new_version "$checkout" >"$tmp/new" ||
  die "can't read $source; nothing was changed"
grep -q '^schemaVersion:' "$tmp/new" ||
  die "$source is not an env file (no schemaVersion); nothing was changed"

if [[ ! -f $base ]]; then
  if ! diff -u -L "$host_file" -L "new version" "$tmp/host" "$tmp/new"; then
    finish_by_hand "no base in $base, so your options can't be told from old defaults"
  fi
  record_base
  echo "$host_file is up to date with $source"
  exit 0
fi

set_pins "$tmp/new" "$tmp/host" >"$tmp/host-pinned"
set_pins "$tmp/new" "$base" >"$tmp/base-pinned"
rc=0
git merge-file -p -L "your file" -L base -L "new version" \
  "$tmp/host-pinned" "$tmp/base-pinned" "$tmp/new" >"$tmp/merged" || rc=$?
# The exit code is the number of conflicts, up to 127, or an error above that.
[[ $rc -le 127 ]] || die "git merge-file failed (exit $rc); nothing was changed"

if diff -u -L "$host_file" -L "updated from $source" "$tmp/host" "$tmp/merged"; then
  # The base can still be behind, if the file was updated by hand.
  cmp -s "$tmp/new" "$base" || record_base
  echo "$host_file is up to date with $source"
  exit 0
fi
[[ $rc -eq 0 ]] || finish_by_hand "your options conflict with the new version"

printf 'Write these changes to %s? [y/N] ' "$host_file"
answer=
read -r answer || true
[[ $answer == [yY] ]] || die "aborted; nothing was changed"
cmp -s "$host_file" "$tmp/host" || die "$host_file changed in the meantime; run this again"

mkdir -p -- "$state"
backup="$state/backup-$(date +%Y%m%d-%H%M%S).yaml"
readonly backup
cp -- "$host_file" "$backup"
# Written in place, so a symlink into a dotfiles repo stays one.
cat "$tmp/merged" >"$host_file" || die "writing $host_file failed; the previous version is in $backup"
record_base

echo "updated $host_file; the previous version is in $backup"
echo "Existing sandboxes don't pick up kit changes until you recreate them:"
echo "https://github.com/tho/sbxenv/blob/main/docs/sandboxes.md#recreate"
