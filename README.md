# sbxenv

An environment file for [Docker Sandboxes](https://docs.docker.com/ai/sandboxes/) (`sbx`). Install it as `~/.sbxenv.yaml`.

To create or start a sandbox:

```sh
cd myrepo && sbx env run
```

Agents work in a private clone of the repo, inside a microVM.

## What's in a sandbox

| Kit | Adds |
|---|---|
| `sbx/shell` | Base sandbox: bash, git, `gh`, Docker and python |
| `sbx/antigravity-mixin` | `agy` (Google Antigravity); no sessions kit |
| `sbx/claude-{mixin,sessions}` | `claude` (Claude Code), sessions and memory |
| `sbx/codex-{mixin,sessions}` | `codex` and its sessions |
| `sbx/cursor-{mixin,sessions}` | `cursor-agent` and its chats, commented out |
| `sbx/pi-{mixin,sessions}` | `pi` and its sessions, commented out; use instead of Claude (both own the `anthropic` credential) |
| [`kits/config`](kits/config) | Your git identity, and optional [dotfiles](docs/dotfiles.md) applied with [chezmoi](https://chezmoi.io) at create |

The `-sessions` kits keep agent state on your Mac, per sandbox name, across `sbx env rm`. Remove any kit except `sbx/shell`, or uncomment the others, in `~/.sbxenv.yaml`.

## Requirements

- macOS with [sbx](https://docs.docker.com/ai/sandboxes/), signed in with `sbx login`.
- Either Docker Desktop running, or `export SBX_KIT_BUILDER=sandbox` in your shell profile (builds `kits/config` in a sandbox).

## Install

Install from GitHub, or from a checkout if you want to change the kit. Both write `~/.sbxenv.yaml` and keep a copy of it as installed, which [upgrades](docs/sandboxes.md#upgrade) need to tell your options from the defaults.

### Without a checkout

Download `sbxenv.remote.yaml`. It pins `kits/config` to a commit of this repo on GitHub:

```sh
curl -fsSL -o ~/.sbxenv.yaml https://raw.githubusercontent.com/tho/sbxenv/main/sbxenv.remote.yaml &&
  mkdir -p ~/.local/state/sbxenv && cp ~/.sbxenv.yaml ~/.local/state/sbxenv/base.yaml
```

By default, sbx installs kits only from `docker.io/`. Allow this repo's owner once (read [Kit sources](docs/security.md#kit-sources) first; keep any sources you already allow):

```sh
sbx settings set kit.allowedSources '["docker.io/","github.com/tho/"]'
```

### From a checkout

Clone the repo and point `~/.sbxenv.yaml` at its kit:

```sh
git clone https://github.com/tho/sbxenv && cd sbxenv
sed "s|/path/to/sbxenv|$PWD|" sbxenv.example.yaml > ~/.sbxenv.yaml &&
  mkdir -p ~/.local/state/sbxenv && cp ~/.sbxenv.yaml ~/.local/state/sbxenv/base.yaml
```

Changes to `kits/config` take effect in the next sandbox you create.

## Secrets

Authenticate each agent you use:

| Agent | Setup |
|---|---|
| Antigravity | `sbx secret set google` (Gemini API key), or sign in with Google on first run |
| Claude Code | `sbx secret set anthropic` (API key); `/login` inside Claude Code for OAuth ([details](https://docs.docker.com/ai/sandboxes/agents/claude-code/#authentication)) |
| Codex | `sbx secret set openai [--oauth]` ([details](https://docs.docker.com/ai/sandboxes/agents/codex/#authentication)) |
| Cursor | `sbx secret set cursor` (API key), or sign in on first run ([details](https://docs.docker.com/ai/sandboxes/agents/cursor/#authentication)) |
| Pi | `sbx secret set anthropic`, the secret Claude Code uses; don't run `pi auth login` in the sandbox |

Optionally, for `gh` and `git push` to GitHub, store your `gh` token. Agents in every sandbox get the token's full reach, so read [Credentials](docs/security.md#credentials) first:

```sh
sbx secret set github --command 'gh auth token'
```

## Usage

Run `sbx env run` from the repo's main host checkout, not from a git worktree. You get a bash shell in the clone, at the same path as your checkout; start an agent there.

The sandbox is named `shell-<repo directory>` and stops shortly after its last session disconnects, stopping its agents with it (`sbx stop shell-myrepo` stops it at once). While it runs, your host checkout has a `sandbox-<name>` remote. Fetch before the sandbox stops (or start it again to restore the remote) and review as usual:

```sh
git fetch sandbox-shell-myrepo
git diff main...refs/sandboxes/shell-myrepo/feat-x
git branch feat-x refs/sandboxes/shell-myrepo/feat-x
```

Fetched branches stay under `refs/sandboxes/` after the sandbox stops. Before you build a branch or open it in an editor, read [Fetched branches](docs/security.md#fetched-branches).

## Documentation

- [Sandboxes](docs/sandboxes.md): names, the clone, disks, GitHub, recreating, upgrading
- [Dotfiles](docs/dotfiles.md): apply your chezmoi repo in every new sandbox, and allow the hosts it needs
- [Security](docs/security.md): what agents can read and reach, fetched branches, a repo's own `sbxenv.yaml`
- [Kits](kits/README.md): change the kit, bump a pin, publish

## License

[The Unlicense](LICENSE): public domain. The tools the kits download keep their own licenses.
