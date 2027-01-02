#!/usr/bin/env bash
# Carry a sandbox's whole clone, .git and ignored files included, across a
# recreate, as a tar archive on this Mac.
#
#   sbx-carry.sh recreate [-n NAME] [-f ARCHIVE] [-y]
#   sbx-carry.sh save     [-n NAME] [-f ARCHIVE] [-y]
#   sbx-carry.sh restore  [-n NAME] [-f ARCHIVE] [-y] [-k]
#
#   -n, --name NAME  sandbox name, as passed to `sbx env run --name`;
#                    default: the name `sbx env run` uses in this directory
#   -f ARCHIVE       archive path; default ~/.cache/sbx-carry/<name>.tgz
#   -y               don't ask before replacing the sandbox (recreate),
#                    overwriting an archive (save) or replacing the clone
#                    (restore)
#   -k               keep the archive after a restore
#
# Run it from the root of the repo's host checkout. recreate shows the plan,
# asks once, and then does the equivalent of:
#
#   sbx stop NAME && sbx-carry.sh save && sbx env rm --force &&
#     sbx env run --detach --clone && sbx-carry.sh restore
#
# The stop ends running agents, so that they don't change files during the
# save. save and restore on their own don't stop the sandbox.
#
# It stops at the first failure. Once the archive is written, a failure or
# Ctrl-C keeps it and prints the commands that finish the job. sbx env run may
# still ask for approval of its plan.
#
# restore empties the clone, extracts the archive and then deletes it. An
# archive that still exists is therefore work not yet restored: save asks
# before overwriting it, and recreate refuses to, even with -y. restore
# refuses an archive that is unreadable or has no .git/HEAD.
#
# restore only touches a sandbox created in clone mode. Otherwise the same
# path in the sandbox is this checkout, and it refuses.
#
# Transport: tar streamed over ssh to <name>.sbx, so run `sbx setup ssh` once.
# Requires sbx, ssh and git on the host; runs under macOS's bash 3.2.
set -euo pipefail
set -f
user_umask=$(umask)
readonly user_umask
umask 077

readonly SCRIPT_NAME=sbx-carry

# Prints the usage lines to stdout.
usage() {
  echo "usage: $SCRIPT_NAME recreate [-n NAME] [-f ARCHIVE] [-y]"
  echo "       $SCRIPT_NAME save     [-n NAME] [-f ARCHIVE] [-y]"
  echo "       $SCRIPT_NAME restore  [-n NAME] [-f ARCHIVE] [-y] [-k]"
}

# Prints "$SCRIPT_NAME: <args>" to stderr and exits 1.
die() {
  printf '%s: %s\n' "$SCRIPT_NAME" "$*" >&2
  exit 1
}

# Asks the question in $1 and returns 0 only on a "y" answer. Always returns
# 0 when -y was given.
confirm() {
  local answer
  [[ -z $assume_yes ]] || return 0
  printf '%s [y/N] ' "$1"
  read -r answer || return 1
  [[ $answer == [yY] ]]
}

# Prints the sandbox name in the `sbx env plan` output $1.
plan_name() {
  awk '$1 == "Name:" { print $2; exit }' <<<"$1"
}

# Prints the sandbox name `sbx env run` would use in the current directory.
# sbx resolves it from --name, the env files' name: and <agent>-<directory>,
# so ask sbx rather than rebuild that here.
derived_name() {
  local plan name
  # A plan with pending changes may exit non-zero; only the Name line matters.
  plan=$(sbx env plan --skip-host-commands 2>/dev/null) || true
  name=$(plan_name "$plan")
  [[ -n $name ]] || return 1
  printf '%s\n' "$name"
}

# EXIT trap: removes temporary files and, when recreate stopped after the
# archive was written, prints how to finish.
part=
probe=
step=
cleanup() {
  [[ -z $part ]] || rm -f -- "$part"
  [[ -z $probe ]] || rm -f -- "$probe"
  [[ -z $step ]] || recovery_hint >&2
}

# Prints the recreate step that didn't finish and the commands left to run.
recovery_hint() {
  local name_q archive_q dir_q script_q var value_q sizes=
  printf -v name_q '%q' "$sandbox"
  printf -v archive_q '%q' "$archive"
  printf -v dir_q '%q' "$dir"
  printf -v script_q '%q' "$0"
  # Disk sizes can come from the environment, which a new shell won't have.
  for var in ${!DOCKER_SANDBOXES_@}; do
    [[ $var == *_SIZE ]] || continue
    printf -v value_q '%q' "${!var}"
    sizes+="$var=$value_q "
  done
  echo
  echo "$SCRIPT_NAME: recreate stopped at the $step step; your work is in $archive"
  if [[ $step == remove ]]; then
    echo "$SCRIPT_NAME: $sandbox may still exist; changes made in it from now on are not in the archive"
  fi
  echo "To finish, run:"
  echo "  cd $dir_q"
  if [[ $step == remove ]]; then
    echo "  sbx env rm --force --name $name_q"
  fi
  # Also after a failed restore, in case the create was declined: it only
  # starts a sandbox that already exists.
  echo "  ${sizes}sbx env run --detach --clone --name $name_q"
  echo "  $script_q restore -n $name_q -f $archive_q"
}

# Creates the probe file that the remote code in $clone_check looks for.
make_probe() {
  [[ -d $dir/.git ]] || die "$dir/.git is not a directory; run from the main checkout"
  probe=$(mktemp "$dir/.git/sbx-carry-probe.XXXXXX") || die "can't write to $dir/.git"
  local probe_name=${probe##*/}
  [[ $probe_name =~ ^sbx-carry-probe\.[A-Za-z0-9]+$ ]] || die "unexpected probe name"
  clone_check="
    cd $remote_dir || exit 10
    [ -e /run/sandbox/source/.git/$probe_name ] || exit 11
    [ ! -e .git/$probe_name ] || exit 12
  "
}

# Dies if $1 is an exit code of $clone_check. $2 ends the message.
check_clone_rc() {
  case $1 in
    10) die "no $dir in the sandbox; $2" ;;
    11) die "refusing: $host has no clone of this checkout; $2" ;;
    12) die "refusing: $dir in $host is this host checkout, not a clone; $2" ;;
  esac
}

# Writes the sandbox's clone to $archive.
save_clone() {
  mkdir -p -- "$(dirname -- "$archive")"
  part="$archive.part"
  # stdin stays with this script: sbx env run may need it for its prompt.
  ssh -T "$host" "tar -C $remote_dir --one-file-system --exclude=./lost+found -czf - ." </dev/null >"$part" ||
    die "saving $host:$dir failed"
  tar -tzf "$part" >/dev/null || die "archive is unreadable, kept nothing"
  # bsdtar accepts an empty file as an archive, and recreate deletes the
  # original next, so make sure that the repo is in there.
  if [[ $action == recreate ]]; then
    tar -tzf "$part" ./.git/HEAD >/dev/null || die "archive has no .git/HEAD, kept nothing"
  fi
  mv -f -- "$part" "$archive"
  part=
  [[ $action != recreate ]] || step=remove
  echo "saved $host:$dir to $archive ($(du -h -- "$archive" | cut -f1 | tr -d ' '))"
  echo "it may hold secrets; restore deletes it"
}

# Dies unless $archive is a complete archive of a clone. restore_clone empties
# the clone before tar would notice.
check_archive() {
  [[ -f $archive && -r $archive ]] || die "no archive at $archive; the clone is unchanged"
  tar -tzf "$archive" ./.git/HEAD >/dev/null ||
    die "$archive is unreadable or has no .git/HEAD; the clone and the archive are unchanged"
}

# Replaces everything in the sandbox's clone with $archive, then deletes the
# archive unless -k was given.
restore_clone() {
  local rc=0
  # The remote rm -rf must only ever hit a sandbox's private clone. In a
  # sandbox without clone mode the same path is this checkout, mounted
  # read-write. A probe file in the host's .git tells them apart: a clone
  # doesn't have it, while the read-only mount of this checkout at
  # /run/sandbox/source, which only clone mode has, does.
  make_probe

  # The clone is its own disk: empty it, but keep the mount point and the
  # filesystem's lost+found, and stay off anything mounted inside it.
  ssh -T "$host" "
    $clone_check
    find . -mindepth 1 -xdev -path ./lost+found -prune -o -type d ! -perm -u=rwx -exec chmod u+rwx {} \; || exit 13
    find . -mindepth 1 -maxdepth 1 ! -name lost+found -exec rm -rf --one-file-system {} + || exit 13
    tar --exclude=./lost+found -xzpf -
  " <"$archive" || rc=$?
  check_clone_rc "$rc" "nothing was changed and the archive is kept"
  [[ $rc -eq 0 ]] || die "restoring to $host:$dir failed (exit $rc); the clone may be empty or incomplete, but the archive is kept"
  step=
  echo "restored $archive to $host:$dir"
  if [[ -n $keep ]]; then
    echo "kept the archive; it may hold secrets"
  else
    rm -f -- "$archive"
    echo "deleted the archive"
  fi
}

# Shows the plan, asks, and then stops, saves, removes, creates and restores.
recreate() {
  local plan planned rc=0

  # The sandbox is deleted below, so never overwrite work not yet restored.
  [[ ! -e $archive && ! -L $archive ]] ||
    die "$archive already exists and may be work that was never restored; restore it, or delete it if you don't need it"

  # sbx exits 0 for pending changes and non-zero for env files it can't read.
  # It doesn't check that the kits exist; that only shows at create.
  plan=$(sbx env plan --clone --name "$sandbox") || rc=$?
  printf '%s\n\n' "$plan"
  [[ $rc -eq 0 ]] || die "sbx env plan failed (exit $rc); nothing was changed"
  planned=$(plan_name "$plan")
  [[ $planned == "$sandbox" ]] ||
    die "sbx env plan doesn't describe $sandbox; nothing was changed"

  echo "Sandbox: $sandbox"
  echo "This saves $host:$dir, then deletes the sandbox and creates it again."
  echo "Anything outside the clone is lost, unless a kit keeps it on the host."
  echo "Its disks get the sizes set in the env files or in DOCKER_SANDBOXES_* now."
  echo "Removing it runs any preRemove host commands in the env files without asking."
  confirm "Stop $sandbox, ending any running agents, and recreate it?" || die "aborted; nothing was changed"

  # Refuse now what restore would refuse after the sandbox is gone.
  make_probe
  ssh -T "$host" "$clone_check" </dev/null || rc=$?
  # sbx env run may copy .git, and restore would take a copied probe for the
  # host checkout.
  rm -f -- "$probe"
  probe=
  check_clone_rc "$rc" "nothing was changed"
  [[ $rc -eq 0 ]] || die "can't check $host for a clone (exit $rc); nothing was changed"

  # A child that handles Ctrl-C itself may still exit 0. Stop anyway.
  trap 'exit 130' INT
  trap 'exit 143' TERM
  trap 'exit 129' HUP
  # End agents, so that they don't write during the save. Stopping a stopped
  # sandbox succeeds too.
  (umask "$user_umask" && sbx stop "$sandbox") </dev/null ||
    die "stopping $sandbox failed; nothing was deleted"
  save_clone
  umask "$user_umask" # sbx may create files on the host
  # --force, because the save's ssh started the sandbox again.
  sbx env rm --force --name "$sandbox" || die "removing $sandbox failed"
  step=create
  # The env files may have turned clone mode off since; restore needs it.
  sbx env run --detach --clone --name "$sandbox" || die "creating $sandbox failed"
  step=restore
  restore_clone
}

case ${1:-} in
  recreate | save | restore) readonly action=$1 ;;
  -h | --help)
    usage
    exit 0
    ;;
  *)
    usage >&2
    exit 1
    ;;
esac
shift

sandbox=
archive=
assume_yes=
keep=
while [[ $# -gt 0 ]]; do
  case $1 in
    -n | --name | -f)
      [[ $# -ge 2 ]] || die "$1 requires an argument"
      if [[ $1 == -f ]]; then archive=$2; else sandbox=$2; fi
      shift 2
      ;;
    -y)
      assume_yes=1
      shift
      ;;
    -k)
      [[ $action == restore ]] || die "-k only applies to restore"
      keep=1
      shift
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *) die "unknown argument: $1" ;;
  esac
done

# sbx names the sandbox after, and clones, the directory it runs in.
root=$(git rev-parse --show-toplevel 2>/dev/null) || die "not in a git checkout"
[[ $(pwd -P) == "$root" ]] ||
  die "run from the checkout's root, $root, as with sbx env run"
# The sandbox has the path as sbx saw it, with symlinks such as macOS's /tmp
# unresolved, while git resolves them.
dir=$(pwd -L)
readonly dir

if [[ -z $sandbox ]]; then
  sandbox=$(derived_name) ||
    die "can't get the sandbox name from sbx env plan; pass -n NAME"
fi
readonly sandbox
readonly name_re='^[A-Za-z0-9][A-Za-z0-9.-]*$'
[[ $sandbox =~ $name_re ]] || die "invalid sandbox name: $sandbox"
readonly host="$sandbox.sbx"
readonly archive=${archive:-${XDG_CACHE_HOME:-$HOME/.cache}/sbx-carry/$sandbox.tgz}

[[ $dir == /?* ]] || die "unexpected checkout path: $dir"

# ssh joins its arguments into one string for the remote shell, so the path
# is single-quoted here, which any POSIX shell reads back literally.
readonly sq="'\\''"
readonly remote_dir="'${dir//\'/$sq}'"

clone_check=
trap cleanup EXIT

case $action in
  recreate) recreate ;;
  save)
    if [[ -e $archive ]]; then
      confirm "$archive, saved $(date -r "$archive" '+%Y-%m-%d %H:%M'), was never restored. Overwrite it?" ||
        die "kept the existing archive"
    fi
    save_clone
    ;;
  restore)
    check_archive
    confirm "Replace everything in $host:$dir with $archive, saved $(date -r "$archive" '+%Y-%m-%d %H:%M')?" ||
      die "aborted"
    restore_clone
    ;;
esac
