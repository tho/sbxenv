#!/usr/bin/env bash
# Tests sbx-carry.sh against stub sbx and ssh commands. The ssh stub
# runs the real remote commands on a directory that stands in for the
# sandbox's clone, so it needs GNU tools: run it on Linux with `make test`.
#
# CARRY_BASH selects the bash that runs the script, e.g. a bash 3.2.
set -euo pipefail

script=$(cd "$(dirname "$0")" && pwd)/sbx-carry.sh
readonly script
readonly carry_bash=${CARRY_BASH:-bash}
tmp=$(cd "$(mktemp -d)" && pwd -P)
readonly tmp
trap 'rm -rf -- "$tmp"' EXIT
# Only the cases that pipe input in have any.
exec </dev/null

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com
export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

# The space and quote check the quoting of paths sent over ssh.
export HOST_DIR="$tmp/it's a repo" CLONE="$tmp/clone" LOG="$tmp/log"
export XDG_CACHE_HOME="$tmp/cache"
readonly default_archive="$XDG_CACHE_HOME/sbx-carry/shell-repo.tgz"

mkdir "$tmp/bin"
cat >"$tmp/bin/sbx" <<'STUB'
#!/usr/bin/env bash
echo "sbx $*" >>"$LOG"
action=$2 name=shell-repo
# sbx stop NAME; the others are sbx env ACTION [--name NAME].
[[ $1 != stop ]] || action=stop name=$2
while [[ $# -gt 0 ]]; do
  [[ $1 != --name ]] || name=$2
  shift
done
[[ ${FAIL:-} != "$action" ]] || exit 1
if [[ ${INTERRUPT:-} == "$action" ]]; then
  # Like a child that handles Ctrl-C itself and exits 0.
  trap '' INT
  kill -INT -- "-$(ps -o pgid= -p $$ | tr -d ' ')"
fi
case $action in
  plan)
    printf 'Name: %s\n+ kits\n' "${PLAN_NAME:-$name}"
    exit "${PLAN_RC:-0}"
    ;;
  stop)
    cat >/dev/null
    umask >"$LOG.stop-umask"
    ;;
  rm) rm -rf -- "$CLONE" ;;
  run)
    # Without --force, sbx asks here, so the terminal must still be stdin.
    [[ -z ${ASK:-} ]] || { read -r answer && echo "run answer: $answer" >>"$LOG"; }
    git clone -q "$HOST_DIR" "$CLONE"
    echo hook >"$CLONE/written-at-create"
    umask >"$LOG.umask"
    ;;
esac
STUB
cat >"$tmp/bin/ssh" <<'STUB'
#!/usr/bin/env bash
# ssh -T HOST COMMAND
cmd=$3 kind=probe
[[ $cmd != *' -czf '* ]] || kind=save
[[ $cmd != *' -xzpf '* ]] || kind=restore
echo "ssh $2 $kind" >>"$LOG"
[[ ${FAIL:-} != "$kind" ]] || exit 255
# Real ssh reads stdin even if the remote command doesn't.
[[ $kind == restore ]] || cat >/dev/null
sq="'\\''"
quoted="'${HOST_DIR//\'/$sq}'"
source=$quoted
[[ -z ${NO_CLONE:-} ]] || source=/nonexistent
clone="'${CLONE//\'/$sq}'"
cmd=${cmd//"$quoted"/"$clone"}
cmd=${cmd//\/run\/sandbox\/source/"$source"}
if [[ ${INTERRUPT:-} == "$kind" ]]; then
  kill -INT -- "-$(ps -o pgid= -p $$ | tr -d ' ')"
  sleep 5
fi
case $kind-${SAVE_AS:-} in
  save-truncated) sh -c "$cmd" | head -c 200 ;;
  save-empty) tar -czf - -T /dev/null ;;
  *) sh -c "$cmd" ;;
esac
STUB
chmod +x "$tmp/bin/sbx" "$tmp/bin/ssh"
export PATH="$tmp/bin:$PATH"

failures=0
# Runs the command in $2... and reports it under the name $1.
check() {
  local what=$1
  shift
  if "$@"; then
    echo "ok   $case_name: $what"
  else
    echo "FAIL $case_name: $what"
    failures=$((failures + 1))
  fi
}
not() { ! "$@"; }
logged() { grep -qF -- "$1" "$LOG"; }
printed() { grep -qF -- "$1" "$tmp/out"; }

# Starts the case $1 with a new host checkout and a clone that holds one of
# each kind of work.
setup() {
  case_name=$1
  rm -rf -- "$HOST_DIR" "$CLONE" "$XDG_CACHE_HOME"
  : >"$LOG"
  git init -q -b main "$HOST_DIR"
  echo '*.ignored' >"$HOST_DIR/.gitignore"
  echo one >"$HOST_DIR/file"
  echo one >"$HOST_DIR/deleted"
  git -C "$HOST_DIR" add .
  git -C "$HOST_DIR" commit -qm one
  git clone -q "$HOST_DIR" "$CLONE"
  echo stashed >"$CLONE/file"
  git -C "$CLONE" stash -q
  git -C "$CLONE" branch unpushed
  echo modified >"$CLONE/file"
  rm "$CLONE/deleted"
  echo untracked >"$CLONE/new"
  echo ignored >"$CLONE/x.ignored"
}

# Runs recreate with input $1 and the arguments $2..., setting $rc.
run_recreate() {
  local input=$1
  shift
  rc=0
  (cd "$HOST_DIR" && printf %b "$input" | timeout 20 "$carry_bash" "$script" recreate "$@") >"$tmp/out" 2>&1 || rc=$?
}

work_present() {
  [[ $(cat "$CLONE/file") == modified && $(cat "$CLONE/new") == untracked &&
    $(cat "$CLONE/x.ignored") == ignored &&
    ! -e $CLONE/deleted && ! -e $CLONE/written-at-create ]] &&
    git -C "$CLONE" rev-parse -q --verify unpushed >/dev/null &&
    [[ $(git -C "$CLONE" show 'stash@{0}:file') == stashed ]]
}
no_temp_files() {
  [[ -z $(find "$HOST_DIR/.git" "$CLONE/.git" -name 'sbx-carry-probe.*' 2>/dev/null) &&
    -z $(find "$XDG_CACHE_HOME" -name '*.part' 2>/dev/null) ]]
}
sandbox_untouched() {
  [[ $rc -ne 0 ]] && not logged "sbx env rm" && work_present && no_temp_files
}

setup "success"
umask 022
ASK=1 run_recreate 'y\nplan-ok\n'
check "exits 0" test "$rc" -eq 0
check "all work is in the new clone" work_present
check "archive is gone" test ! -e "$default_archive"
check "no temporary files" no_temp_files
check "prints the plan" printed "+ kits"
check "sbx runs with the caller's umask" test "$(cat "$LOG.umask")" = 0022
check "sbx stop runs with the caller's umask" test "$(cat "$LOG.stop-umask")" = 0022
check "asks to stop and recreate" printed "Stop shell-repo, ending any running agents, and recreate it?"
check "leaves stdin to sbx env run" logged "run answer: plan-ok"
cat >"$tmp/want" <<'WANT'
sbx env plan --skip-host-commands
sbx env plan --clone --name shell-repo
ssh shell-repo.sbx probe
sbx stop shell-repo
ssh shell-repo.sbx save
sbx env rm --force --name shell-repo
sbx env run --detach --clone --name shell-repo
run answer: plan-ok
ssh shell-repo.sbx restore
WANT
check "runs the steps in order" diff "$tmp/want" "$LOG"

# As with /tmp on macOS, the sandbox has the path with the symlink in it.
setup "checkout behind a symlink"
ln -s "$HOST_DIR" "$tmp/link"
HOST_DIR="$tmp/link" run_recreate '' -y
check "exits 0" test "$rc" -eq 0
check "all work is in the new clone" work_present

setup "decline"
run_recreate 'n\n'
check "sandbox untouched" sandbox_untouched
check "prints the plan" printed "+ kits"
check "prints the name" printed "Sandbox: shell-repo"
check "never contacts the sandbox" not logged "ssh "
run_recreate ''
check "end of input declines too" sandbox_untouched

setup "no clone"
NO_CLONE=1 run_recreate '' -y
check "sandbox untouched" sandbox_untouched
check "says why" printed "has no clone of this checkout"
check "never stops it" not logged "sbx stop"

setup "host checkout mounted in place of a clone"
CLONE=$HOST_DIR run_recreate '' -y
check "never removes" not logged "sbx env rm"
check "says why" printed "is this host checkout, not a clone"
check "exits non-zero" test "$rc" -ne 0
check "checkout intact" test -f "$HOST_DIR/file"

# restore on its own has no other check before it empties the directory.
for target in none host; do
  setup "restore, clone: $target"
  (cd "$HOST_DIR" && "$carry_bash" "$script" save) >/dev/null 2>&1
  echo sentinel >"$HOST_DIR/sentinel"
  rc=0
  if [[ $target == none ]]; then
    (cd "$HOST_DIR" && NO_CLONE=1 "$carry_bash" "$script" restore -y) >"$tmp/out" 2>&1 || rc=$?
  else
    (cd "$HOST_DIR" && CLONE=$HOST_DIR "$carry_bash" "$script" restore -y) >"$tmp/out" 2>&1 || rc=$?
  fi
  check "refuses" test "$rc" -ne 0
  check "says so" printed "refusing: "
  check "clone intact" work_present
  check "checkout intact" test -f "$HOST_DIR/sentinel"
  check "keeps the archive" test -s "$default_archive"
done

for flag in '' -y; do
  setup "existing archive ${flag:-without -y}"
  mkdir -p "$(dirname "$default_archive")"
  echo precious >"$default_archive"
  run_recreate 'y\n' ${flag:+"$flag"}
  check "sandbox untouched" sandbox_untouched
  check "names the archive" printed "$default_archive"
  check "archive unchanged" test "$(cat "$default_archive")" = precious
done

setup "plan fails"
FAIL=plan run_recreate 'y\n' -n shell-repo
check "sandbox untouched" sandbox_untouched

setup "plan prints a name but fails"
PLAN_RC=1 run_recreate '' -y -n shell-repo
check "sandbox untouched" sandbox_untouched
check "says why" printed "sbx env plan failed (exit 1)"

setup "plan for another sandbox"
PLAN_NAME=someone-else run_recreate 'y\n' -n shell-repo
check "sandbox untouched" sandbox_untouched

for fail in probe stop save; do
  setup "$fail fails"
  FAIL=$fail run_recreate 'y\n'
  check "sandbox untouched" sandbox_untouched
  check "leaves no archive" test ! -e "$default_archive"
done

setup "stop fails before the save"
FAIL=stop run_recreate 'y\n'
check "says why" printed "stopping shell-repo failed; nothing was deleted"
check "never saves" not logged "ssh shell-repo.sbx save"

for kind in truncated empty; do
  setup "$kind archive"
  SAVE_AS=$kind run_recreate 'y\n'
  check "sandbox untouched" sandbox_untouched
  check "leaves no archive" test ! -e "$default_archive"
done

# restore must refuse these before it empties the clone.
for kind in garbage truncated wrong directory; do
  setup "restore, archive: $kind"
  archive="$tmp/$kind.tgz"
  mkdir -p "$tmp/other"
  echo other >"$tmp/other/file"
  case $kind in
    garbage) echo "not an archive" >"$archive" ;;
    # Keeps all but the end, so .git/HEAD may well be in there.
    truncated) tar -C "$CLONE" -czf - . | head -c -100 >"$archive" ;;
    wrong) tar -C "$tmp/other" -czf "$archive" . ;;
    directory) mkdir "$archive" ;;
  esac
  cp -R "$archive" "$tmp/before"
  rc=0
  (cd "$HOST_DIR" && "$carry_bash" "$script" restore -y -f "$archive") >"$tmp/out" 2>&1 || rc=$?
  check "refuses" test "$rc" -ne 0
  check "says so" printed "the clone"
  check "never contacts the sandbox" not logged "ssh "
  check "clone intact" work_present
  check "archive intact" diff -r "$tmp/before" "$archive"
  rm -rf -- "$tmp/before"
done

# Runs the printed recovery commands and checks that they finish the job.
recovers() {
  grep '^  ' "$tmp/out" >"$tmp/recover"
  printf 'y\n' | bash -e "$tmp/recover" >/dev/null 2>&1 && work_present && [[ ! -e $archive ]]
}

readonly custom="$tmp/my archive.tgz"
for spec in rm:remove run:create restore:restore; do
  setup "${spec%:*} fails"
  archive=$custom
  DOCKER_SANDBOXES_ROOT_SIZE=30g FAIL=${spec%:*} run_recreate 'y\n' -n other -f "$archive"
  check "exits non-zero" test "$rc" -ne 0
  check "keeps the archive" test -s "$archive"
  check "names the step" printed "stopped at the ${spec#*:} step"
  check "repeats disk sizes" printed "  DOCKER_SANDBOXES_ROOT_SIZE=30g sbx env run --detach --clone --name other"
  check "every sbx call has the name" not grep -vE '^ssh other\.sbx |^sbx stop other$|^sbx env .*--name other$' "$LOG"
  check "default archive unused" test ! -e "$XDG_CACHE_HOME"
  check "printed commands finish the job" recovers
  check "no temporary files" no_temp_files
done

for spec in rm:remove run:create; do
  setup "Ctrl-C during ${spec%:*}"
  archive=$default_archive
  rc=0
  (cd "$HOST_DIR" && INTERRUPT=${spec%:*} setsid -w "$carry_bash" "$script" recreate -y) >"$tmp/out" 2>&1 || rc=$?
  check "exits 130" test "$rc" -eq 130
  check "stops there" not logged "ssh shell-repo.sbx restore"
  check "keeps the archive" test -s "$archive"
  check "names the step" printed "stopped at the ${spec#*:} step"
done

for step in stop save; do
  setup "Ctrl-C during $step"
  rc=0
  (cd "$HOST_DIR" && INTERRUPT=$step setsid -w "$carry_bash" "$script" recreate -y) >"$tmp/out" 2>&1 || rc=$?
  check "sandbox untouched" sandbox_untouched
  check "leaves no archive" test ! -e "$default_archive"
done

setup "save and restore on their own"
rc=0
(cd "$HOST_DIR" && "$carry_bash" "$script" save && rm -rf "$CLONE" && git clone -q . "$CLONE" &&
  "$carry_bash" "$script" restore -y -k) >"$tmp/out" 2>&1 || rc=$?
check "exits 0" test "$rc" -eq 0
check "all work is in the new clone" work_present
check "-k keeps the archive" test -s "$default_archive"
echo n | (cd "$HOST_DIR" && "$carry_bash" "$script" save) >"$tmp/out" 2>&1 && rc=0 || rc=$?
check "save asks before overwriting" test "$rc" -ne 0
(cd "$HOST_DIR" && "$carry_bash" "$script" save -y) >"$tmp/out" 2>&1 && rc=0 || rc=$?
check "save -y overwrites" test "$rc" -eq 0

[[ $failures -eq 0 ]] || { echo "$failures failed"; exit 1; }
echo "all passed"
