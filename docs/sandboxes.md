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

Kits, secrets, ports, mounts and disk sizes only take effect at create. To apply changes to them and keep your work, run [`scripts/sbx-carry.sh`](../scripts/sbx-carry.sh) `recreate` (see [Keep uncommitted work](#keep-uncommitted-work)).

To start over with an empty sandbox instead, use `sbx env rm`. It deletes the sandbox and its clone, so fetch first. If the sandbox is running, exit its sessions and wait for it to stop, run `sbx stop <name>`, or pass `--force`. Run `sbx env run` to create a fresh one.

Agent sessions from the `-sessions` kits survive on your Mac, per sandbox name, and reattach when you create a new sandbox with the same name (`sbx inspect <name>` lists the directories under `host_mounts`):

| Kit | Keeps |
|---|---|
| `sbx/claude-sessions` | `~/.claude/projects` (sessions and memory), `sessions`, `todos`, `shell-snapshots`, `statsig`, `jobs` |
| `sbx/codex-sessions` | `~/.codex/sessions`, `archived_sessions` |
| `sbx/cursor-sessions` | `~/.cursor/chats`, `acp-sessions` |
| `sbx/pi-sessions` | `~/.pi/agent/sessions`, `extensions`, `skills`, `prompts`, `themes` |

### Keep uncommitted work

The script is in this repo, so you need a checkout of it. `recreate` carries the entire clone across, including uncommitted changes, `.git`, and ignored files. Run `sbx setup ssh` once, then from the root of your host checkout:

```sh
/path/to/sbxenv/scripts/sbx-carry.sh recreate
```

Run it from the same path as `sbx env run`: if that went through a symlink, such as `/tmp` on macOS, use the symlink again. Pass `--name` if the sandbox uses a custom name. If you set disk sizes with `DOCKER_SANDBOXES_*` variables at create, set them again, or the clone may not fit on the new disk. If you passed env file paths or other options to `sbx env run`, [run the steps yourself](#run-the-steps-yourself) instead. It stops the sandbox before the save, which ends any running agents. An editor still connected over ssh could reconnect and write during the save, so close it first. You lose everything outside the clone that no kit keeps on your Mac, such as `$HOME`, apt packages, Docker data, and secrets you added to this sandbox by hand. Anything mounted inside the clone isn't saved either.

It shows the `sbx env plan` output, asks once, then stops the sandbox, saves the clone to a tar archive in `~/.cache/sbx-carry/`, removes the sandbox, creates it again, and restores the clone. `sbx env run` may ask you to approve its own plan. The removal uses `sbx env rm --force`, which runs any `preRemove` host commands without asking, so check for a repo's own `sbxenv.yaml` first (see [Security](security.md#a-repos-own-sbxenvyaml)).

If a step after the save fails, the archive stays and the script prints the commands that finish the job. `recreate` refuses to start while an archive exists, because it may hold work that was never restored.

Restoring overwrites workspace files written at create (such as project config from dotfiles), so rerun `chezmoi apply` from the workspace if your dotfiles changed.

### Run the steps yourself

```sh
sbx stop <name> && /path/to/sbxenv/scripts/sbx-carry.sh save && sbx env rm --force && sbx env run --detach
/path/to/sbxenv/scripts/sbx-carry.sh restore
```

Add your own paths and options to both `sbx env` commands. If the sandbox has a custom name, or your env file sets one, also pass it with `--name` to both `sbx-carry.sh` commands. They can't see your options, and would otherwise save a different sandbox than the one you remove. `save` asks before overwriting an existing archive. `restore` replaces everything in the new clone and deletes the archive, since it may hold secrets (pass `-k` to keep it). It refuses an archive that is unreadable or has no `.git/HEAD`, and leaves the clone as it was.

## Upgrade

1. Update `~/.sbxenv.yaml` with [`scripts/sbxenv-update.sh`](../scripts/sbxenv-update.sh). It keeps your options, shows the diff, and asks before it writes. Without a checkout, download the script, read it, and run it:

   ```sh
   curl -fsSL -o /tmp/sbxenv-update.sh https://raw.githubusercontent.com/tho/sbxenv/main/scripts/sbxenv-update.sh &&
     less /tmp/sbxenv-update.sh &&
     bash /tmp/sbxenv-update.sh
   ```

   From a checkout, run it in the one that `~/.sbxenv.yaml` names, because the new version is read from there:

   ```sh
   git pull
   scripts/sbxenv-update.sh
   ```

   Check the diff before you accept: every `sbx/` kit gets the tag this repo pins and `kits/config` gets its `ref=`, even if you chose another on purpose. Only tags with a digest (`@sha256:`) stay. The previous file is kept in `~/.local/state/sbxenv/`.

   If you installed before the README recorded a base, or if your options conflict with the new version, the script leaves `~/.sbxenv.yaml` unchanged and prints how to finish by hand. Make your edits in `~/.sbxenv.yaml` only: the saved new version must stay without your options, or the next update removes them.

2. Recreate each sandbox with `sbx-carry.sh recreate`, which keeps its clone (see [Recreate](#recreate)). Without a checkout, fetch any unfetched work first (`git fetch sandbox-<name>` while the sandbox is running), then run `sbx env rm` and `sbx env run`. Existing sandboxes don't pick up changes to `~/.sbxenv.yaml` or the kits.

To bump a pin yourself, see [Bump a pinned version](../kits/README.md#bump-a-pinned-version).
