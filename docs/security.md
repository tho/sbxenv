# Security

## Your checkout

Agents can't modify your host checkout or its `.git`, but they can read all of it at `/run/sandbox/source` (including untracked and ignored files such as `.env`).

## Credentials

Your `gh` token never enters the sandbox. The sbx proxy injects it into matching requests, and `GH_TOKEN` inside the sandbox is a placeholder.

The `github` secret still carries the token's full permissions, and secrets are global by default. Agents in every sandbox can act on every repo you can, workflows included. To limit reach, store a fine-grained PAT with `sbx secret set github`, or scope the secret to one sandbox with `--sandbox <name>`.

## Network

A sandbox can reach the hosts in your global sbx policy plus any hosts its kits allow, including [your own](dotfiles.md#allow-more-hosts). Every process in the sandbox shares that access, and the proxy injects a kit's credential into any request to that credential's hosts, regardless of which process sends it.

## Kit sources

A kit's hooks run in every sandbox that uses it, with the same network access and credentials as the agents. `kit.allowedSources` controls where sbx installs kits from. Allowing `github.com/tho/` lets any sbxenv file you run, including [a repo's own](#a-repos-own-sbxenvyaml), use any kit under that GitHub account at any ref.

Each `ref=` in `sbxenv.remote.yaml` is a full commit SHA, so the referenced code can't change. Because the file itself comes from `main`, check the `ref=` in your local copy rather than on GitHub.

## Fetched branches

An agent's branch can change `sbxenv.yaml`, `.claude/`, `.envrc`, build scripts, and similar files. Review it like an untrusted pull request before you build it, run it, or open it in an editor or host agent. `git diff main...<branch>` executes nothing from the branch as long as you haven't checked it out.

## A repo's own sbxenv.yaml

If a repo contains `sbxenv.yaml`, `sbx env run` merges it over your `~/.sbxenv.yaml`. That file can add host commands, mounts, and kits. In an untrusted repo, check for `sbxenv.yaml`, inspect `sbx env plan`, and never pass `--force`.
