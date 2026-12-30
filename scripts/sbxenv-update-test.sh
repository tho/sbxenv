#!/usr/bin/env bash
# Tests sbxenv-update.sh in a temporary HOME, with a stub curl and with env
# files from this repo's git history. Run it with `make test`.
#
# UPDATE_BASH selects the bash that runs the script, e.g. a bash 3.2.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
readonly repo
readonly script="$repo/scripts/sbxenv-update.sh"
readonly update_bash=${UPDATE_BASH:-bash}
tmp=$(cd "$(mktemp -d)" && pwd -P)
readonly tmp
trap 'rm -rf -- "$tmp"' EXIT

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export HOME="$tmp/home" SERVED="$tmp/served"
readonly host="$HOME/.sbxenv.yaml"
readonly state="$HOME/.local/state/sbxenv"
readonly base="$state/base.yaml"
# The space, & and | check that the path is never used as a pattern.
readonly checkout="$tmp/it's a & b|c/sbxenv"

mkdir "$tmp/bin"
cat >"$tmp/bin/curl" <<'STUB'
#!/usr/bin/env bash
[[ $* == "-fsSL https://raw.githubusercontent.com/tho/sbxenv/main/sbxenv.remote.yaml" ]] || exit 2
[[ -f $SERVED ]] || { echo "curl: (6) Could not resolve host" >&2; exit 6; }
cat "$SERVED"
STUB
chmod +x "$tmp/bin/curl"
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
printed() { grep -qF -- "$1" "$tmp/out"; }
has() { grep -qxF -- "$1" "$host"; }

# Prints the env file $2 (remote or example) as of commit $1.
version() { git -C "$repo" show "$1:sbxenv.$2.yaml"; }

# Starts the case $1 on a host installed from GitHub at commit $2, with the
# version of commit 13b992c now on main.
setup() {
  case_name=$1
  rm -rf -- "$HOME" "$checkout"
  mkdir -p "$state"
  version "$2" remote >"$host"
  cp "$host" "$base"
  version 13b992c remote >"$SERVED"
}

# Same for an install from a checkout, with no access to GitHub.
setup_checkout() {
  setup "$1" "$2"
  rm "$SERVED"
  mkdir -p "$checkout"
  version "$2" example | CHECKOUT=$checkout perl -pe 's|/path/to/sbxenv|$ENV{CHECKOUT}|' >"$host"
  cp "$host" "$base"
  version 13b992c example >"$checkout/sbxenv.example.yaml"
}

# Edits the host's file with the sed script $1.
edit() {
  sed "$1" "$host" >"$tmp/edited"
  cat "$tmp/edited" >"$host"
}

# Makes the four edits of a typical host.
set_options() {
  edit '
    s|dotfiles: ""|dotfiles: "https://example.com/dotfiles.git"|
    s|# - docker.io/sbx/cursor|- docker.io/sbx/cursor|
    /antigravity/d
    s|^# sandboxOptions:|sandboxOptions:|
    s|^#   clonedWorkspaceSize: "100g"|  clonedWorkspaceSize: "200g"|
  '
}
options_kept() {
  has '      dotfiles: "https://example.com/dotfiles.git"' &&
    grep -q '^  - docker.io/sbx/cursor-mixin:' "$host" &&
    grep -q '^  - docker.io/sbx/cursor-sessions:' "$host" &&
    not grep -q antigravity "$host" &&
    has 'sandboxOptions:' && has '  clonedWorkspaceSize: "200g"'
}

# Prints checksums of everything in HOME but pending.yaml.
sums() { find "$HOME" -type f ! -name pending.yaml -exec cksum {} + | sort; }
# Runs the script with input $1, setting $rc.
run() {
  rc=0
  before=$(sums)
  printf %b "$1" | "$update_bash" "$script" >"$tmp/out" 2>&1 || rc=$?
}
nothing_changed() { [[ $(sums) == "$before" ]]; }
refused() { [[ $rc -ne 0 ]] && nothing_changed; }
# Runs the command that the script printed to record a base.
run_printed_mv() {
  grep '^  mv ' "$tmp/out" >"$tmp/finish"
  bash -e "$tmp/finish"
}

setup "options" c06c591
set_options
cp "$host" "$tmp/previous"
run 'n\n'
check "decline exits non-zero, changes nothing" refused
check "decline shows the diff" printed "+  - docker.io/sbx/claude-mixin:2.1.358"
run ''
check "end of input declines too" refused
run 'y\n'
check "accept exits 0" test "$rc" -eq 0
check "keeps the options" options_kept
cat >"$tmp/want" <<'WANT'
<   - docker.io/sbx/claude-mixin:2.1.353
>   - docker.io/sbx/claude-mixin:2.1.358
<   - docker.io/sbx/codex-mixin:0.177.4
>   - docker.io/sbx/codex-mixin:0.180.0
<   - docker.io/sbx/cursor-mixin:2026.12.15-99da7c2
>   - docker.io/sbx/cursor-mixin:2026.12.23-045d656
<   # - docker.io/sbx/pi-mixin:1.10.0  # incompatible with Claude: both own the anthropic credential
>   # - docker.io/sbx/pi-mixin:1.12.0  # incompatible with Claude: both own the anthropic credential
<   - source: git+https://github.com/tho/sbxenv.git#ref=42ff31795b9c6e96632a7b13f18ef8faec08f295&dir=kits/config
>   - source: git+https://github.com/tho/sbxenv.git#ref=1a373868d30065d952f435081ac157ab7e946d3e&dir=kits/config
WANT
diff "$tmp/previous" "$host" | grep '^[<>]' | sort >"$tmp/got" || true
check "changes only the pins" diff <(sort "$tmp/want") "$tmp/got"
check "keeps a backup" cmp "$tmp/previous" "$state"/backup-*.yaml
check "saves the new base" cmp "$SERVED" "$base"
check "says to recreate" printed "until you recreate them"
run 'y\n'
check "second run exits 0" test "$rc" -eq 0
check "second run writes nothing" nothing_changed
check "second run says so" printed "is up to date"

setup "added, removed and reworded lines" c06c591
set_options
edit 's|^  # - /absolute/path/to/egress|  - /opt/egress|'
awk '
  /claude-sessions/ { next }
  { sub(/^# kits\/config from GitHub/, "# the config kit from GitHub"); print }
  /pi-sessions/ { print "  # - docker.io/sbx/new-mixin:1.0.0" }
' "$SERVED" >"$tmp/edited"
cp "$tmp/edited" "$SERVED"
run 'y\n'
check "exits 0" test "$rc" -eq 0
check "adds the line" has '  # - docker.io/sbx/new-mixin:1.0.0'
check "removes the line" not grep -q claude-sessions "$host"
check "rewords the line" grep -q '^# the config kit from GitHub' "$host"
check "keeps the options" options_kept
check "keeps the host's own kit" has '  - /opt/egress'

setup "pins the host wrote differently" c06c591
edit '
  s|- docker.io/sbx/claude-mixin:.*|- source: "docker.io/sbx/claude-mixin:2.0.0"  # mine|
  s|codex-mixin:0.177.4|&@sha256:abc|
'
cat >"$tmp/own" <<'OWN'
  - docker.io/sbx/other-mixin:3.0.0
  - git+https://github.com/someone/sbxenv.git#ref=abc&dir=kits/config
OWN
sed "/absolute.path.to.egress/r $tmp/own" "$host" >"$tmp/edited"
cp "$tmp/edited" "$host"
run 'y\n'
check "exits 0" test "$rc" -eq 0
check "bumps a quoted tag" has '  - source: "docker.io/sbx/claude-mixin:2.1.358"  # mine'
check "leaves a digest alone" has '  - docker.io/sbx/codex-mixin:0.177.4@sha256:abc'
check "leaves an unknown kit alone" has '  - docker.io/sbx/other-mixin:3.0.0'
check "leaves a fork alone" has '  - git+https://github.com/someone/sbxenv.git#ref=abc&dir=kits/config'

setup "conflict" 1688d05
set_options
run 'y\n'
check "exits non-zero, changes nothing" refused
check "shows the conflict" printed "+<<<<<<< your file"
check "doesn't ask" not printed "[y/N]"
# Finish as printed, with the host's options on the new version.
cp "$state/pending.yaml" "$host"
set_options
run_printed_mv
run ''
check "up to date after the printed steps" printed "is up to date"
check "and nothing to write" nothing_changed

setup "no base" c06c591
set_options
rm "$base"
run 'y\n'
check "exits non-zero, changes nothing" refused
check "shows the difference" printed '-      dotfiles: "https://example.com/dotfiles.git"'
check "says why" printed "no base in $base"
run_printed_mv
check "the printed command records a base" cmp "$SERVED" "$base"

setup "no base, no options" 13b992c
rm "$base"
run ''
check "is up to date" printed "is up to date"
check "records the base" cmp "$SERVED" "$base"

setup "updated by hand" c06c591
cp "$SERVED" "$host"
run ''
check "is up to date" printed "is up to date"
check "moves the base" cmp "$SERVED" "$base"

setup "fetch fails" c06c591
rm "$SERVED"
run 'y\n'
check "exits non-zero, changes nothing" refused
check "says why" printed "can't read https://"
echo '<html><p>schemaVersion: not here</p></html>' >"$SERVED"
run 'y\n'
check "refuses an HTML page" refused
check "says why it refuses" printed "no schemaVersion"

setup "not installed" c06c591
rm "$host"
run 'y\n'
check "refuses" refused
check "says why" printed "install it first"

setup_checkout "checkout" c06c591
set_options
run 'y\n'
check "exits 0" test "$rc" -eq 0
check "keeps the path" has "  - source: $checkout/kits/config"
check "updates the tags" has '  - docker.io/sbx/claude-mixin:2.1.358'
check "keeps the options" options_kept
run 'y\n'
check "second run writes nothing" nothing_changed

setup_checkout "checkout, config kit removed" c06c591
edit '/source: /,/dotfiles: /d'
run 'y\n'
check "still uses the checkout" test "$rc" -eq 0
check "kit stays removed" not grep -q '^[^#]*kits/config' "$host"

setup_checkout "checkout gone" c06c591
rm -r "$checkout"
run 'y\n'
check "exits non-zero, changes nothing" refused

setup "switched from GitHub to a checkout" c06c591
mkdir "$HOME/src"
version 13b992c example >"$HOME/src/sbxenv.example.yaml"
edit "s#git+https.*#$HOME/src/kits/config#"
rm "$SERVED"
run 'y\n'
check "exits 0" test "$rc" -eq 0
check "keeps the path" has "  - source: $HOME/src/kits/config"

setup "own kit in a directory named kits/config" c06c591
edit 's|^  # - /absolute/path/to/egress|  - /opt/mine/kits/config|'
run 'y\n'
check "still updates from GitHub" test "$rc" -eq 0
check "keeps the kit" has '  - /opt/mine/kits/config'

setup "own kits/config, config kit removed" c06c591
edit '/source: /,/dotfiles: /d; s|^  # - /absolute/path/to/egress|  - /opt/mine/kits/config|'
run 'y\n'
check "still updates from GitHub" test "$rc" -eq 0
check "keeps the kit" has '  - /opt/mine/kits/config'

setup_checkout "own kits/config above the checkout's" c06c591
awk '{ print } /^kits:/ { print "  - /opt/mine/kits/config" }' "$host" >"$tmp/edited"
cp "$tmp/edited" "$host"
run 'y\n'
check "still uses the checkout" test "$rc" -eq 0
check "updates the tags" has '  - docker.io/sbx/claude-mixin:2.1.358'
check "keeps the kit" has '  - /opt/mine/kits/config'

setup_checkout "checkout behind" c06c591
version c06c591 example >"$checkout/sbxenv.example.yaml"
run ''
check "names the file it compared with" printed "is up to date with $checkout/sbxenv.example.yaml"

setup "git doesn't work" c06c591
mkdir "$tmp/nogit"
printf '#!/bin/sh\nexit 1\n' >"$tmp/nogit/git"
chmod +x "$tmp/nogit/git"
PATH="$tmp/nogit:$PATH" run 'y\n'
check "exits non-zero, changes nothing" refused
check "says why" printed "git doesn't work"
check "doesn't blame the options" not printed "conflict"

setup "symlink" c06c591
mv "$host" "$HOME/dotfile"
ln -s "$HOME/dotfile" "$host"
run 'y\n'
check "exits 0" test "$rc" -eq 0
check "stays a symlink" test -L "$host"
check "updates its target" cmp "$SERVED" "$HOME/dotfile"

setup "edited while it asks" c06c591
rc=0
rm "$tmp/out"
{
  for _ in {1..100}; do
    if printed "[y/N]" 2>/dev/null; then break; fi
    sleep 0.1
  done
  echo '# late' >>"$host"
  echo y
} | "$update_bash" "$script" >"$tmp/out" 2>&1 || rc=$?
check "exits non-zero" test "$rc" -ne 0
check "says why" printed "changed in the meantime"
check "keeps the edit" has '# late'
check "base unchanged" cmp "$base" <(version c06c591 remote)

[[ $failures -eq 0 ]] || { echo "$failures failed"; exit 1; }
echo "all passed"
