# Sandboxes

## Names

Pass `--name` to create a second sandbox on the same repo (e.g. `sbx env run --name myrepo-spike`), and pass the same `--name` to every subsequent `sbx env` command for it.

Two repos with the same directory name get the same default sandbox name (`shell-<repo directory>`) and share agent sessions (see [Recreate](#recreate)). Give one of them its own `--name`; otherwise `sbx env run --force` in the second repo attaches to the first repo's sandbox.

## The clone

The clone copies your checkout's remotes (typically `origin`). Your host checkout is mounted read-only at `/run/sandbox/source`, so `git fetch /run/sandbox/source` picks up host commits made after create.

Put manual git worktrees under `.worktrees/` in the clone; `kits/config` puts a `.gitignore` in `.worktrees/` and `.claude/worktrees/` that hides them from `git status` in the main checkout only. Don't ignore them in the repo's `.gitignore` or `.git/info/exclude`: those apply in every worktree, so removing a worktree would silently delete any other nested in it.

## Disks

Disk sizes are fixed at create. Defaults are about 50 GB for the clone, 20 GB for the root disk (which holds `$HOME`), and 10 GB for Docker. For large repos, increase the clone disk in `~/.sbxenv.yaml`:

```yaml
sandboxOptions:
  clonedWorkspaceSize: "100g"
```

`rootSize` and `dockerSize` set the other disks. For a single sandbox, set an environment variable instead:

```sh
DOCKER_SANDBOXES_CLONED_WORKSPACE_SIZE=100g sbx env run
```

## GitHub

With the `github` secret set, agents can push to GitHub and open pull requests with `gh pr create`. The secret isn't injected on `uploads.github.com`, so `gh release upload` doesn't authenticate.

## Recreate

`sbx env rm` deletes the sandbox and its clone, so fetch first. If the sandbox is running, exit its sessions and wait for it to stop, run `sbx stop <name>`, or pass `--force`. Run `sbx env run` to create a fresh one.

Agent sessions from the `-sessions` kits survive on your Mac, per sandbox name, and reattach when you create a new sandbox with the same name (`sbx inspect <name>` lists the directories under `host_mounts`):

| Kit | Keeps |
|---|---|
| `sbx/claude-sessions` | `~/.claude/projects` (sessions and memory), `sessions`, `todos`, `shell-snapshots`, `statsig`, `jobs` |
| `sbx/codex-sessions` | `~/.codex/sessions`, `archived_sessions` |
| `sbx/cursor-sessions` | `~/.cursor/chats`, `acp-sessions` |
| `sbx/pi-sessions` | `~/.pi/agent/sessions`, `extensions`, `skills`, `prompts`, `themes` |

### Carry uncommitted work across

To preserve the entire clone (including uncommitted changes, `.git`, and ignored files), use [`scripts/sbx-carry.sh`](../scripts/sbx-carry.sh). Run `sbx setup ssh` once, then from your host checkout:

```sh
/path/to/sbxenv/scripts/sbx-carry.sh save && sbx env rm --force && sbx env run --detach
/path/to/sbxenv/scripts/sbx-carry.sh restore
```

Pass `--name` if the sandbox uses a custom name. `save` writes a tar archive to `~/.cache/sbx-carry/` (asking before overwriting an existing one). `restore` replaces everything in the new clone and deletes the archive, since it may hold secrets (pass `-k` to keep it). Because `restore` overwrites workspace files written at create (such as project config from dotfiles), rerun `chezmoi apply` from the workspace if your dotfiles changed.

## Upgrade

1. Review and apply updates to `~/.sbxenv.yaml`, keeping your options. Without a checkout:

   ```sh
   curl -fsSL https://raw.githubusercontent.com/tho/sbxenv/main/sbxenv.remote.yaml | diff -u - ~/.sbxenv.yaml
   ```

   From a checkout:

   ```sh
   git pull
   sed "s|/path/to/sbxenv|$PWD|" sbxenv.example.yaml | diff -u - ~/.sbxenv.yaml
   ```

2. Fetch any unfetched work from your sandboxes (`git fetch sandbox-<name>` while each is running).
3. Recreate each sandbox with `sbx env rm` and `sbx env run` (see [Recreate](#recreate)). Existing sandboxes don't pick up changes to `~/.sbxenv.yaml` or the kits.

To bump a pin yourself, see [Bump a pinned version](../kits/README.md#bump-a-pinned-version).
