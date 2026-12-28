# Kits

sbxenv ships one kit, [`config`](config), for everything it adds on top of Docker's kits. Put new tools or settings in your dotfiles when possible, otherwise in `config`; don't add another kit.

It consists of a descriptor ([`config.yaml`](config/config.yaml): args, capabilities, hooks) and a recipe ([`config.dockerfile`](config/config.dockerfile): the pinned chezmoi binary), following [sandbox kit spec v3](https://github.com/docker/sandbox-kit-spec). See [docker/sbx-kits-contrib](https://github.com/docker/sbx-kits-contrib) for more examples.

To test a change, [install from a checkout](../README.md#from-a-checkout) and create a new sandbox.

## Descriptor

- Use `kind: mixin`. A sandbox has exactly one workload kit (here `sbx/shell`).
- **Args:**
  - `buildArg:` args are fixed at build time, so changing one rebuilds the kit. Args with `env:` (or no export) resolve at create; use those for per-sandbox values like `dotfiles`.
  - Never interpolate an arg into shell code. Pass it via `env:` (as `config` does with `dotfiles`) or as its own argv element.
  - Constrain each arg's `pattern` to fit where the value lands (e.g. a TOML string or CLI argument).
- Put fixed environment variables in the recipe's `ENV`, not in args.
- Write `/home/agent` in paths, not `${{ kit.env.HOME }}`.

## Recipe

Follow [`config.dockerfile`](config/config.dockerfile):

- One `ADD --checksum` download per architecture.
- A build stage that only extracts the binary (the version is in the URL and `--checksum` pins the bytes, so a wrong pin fails the build).
- A `FROM scratch` overlay of root-owned files, with nothing under `/home` and no `ENTRYPOINT`.
- Release assets compatible with the sandbox's Debian trixie: static builds, or glibc builds targeting glibc 2.41 or older.

## Hooks and capabilities

- **When:** `install` hooks run once at create; `startup` hooks run on every boot and must be idempotent. At create, all `install` hooks run before any `startup` hook.
- **Order:** within a kit, hooks run in list order. Across kits, `requires` and `integrates` run kits that declare `provides` for the named capability first (`requires` also fails create if none does). Unrelated kits run sorted by reference, not list order.
- **Environment:** hooks see only variables listed in `env:`, plus `PATH`, `HOME`, `TERM`, and basic shell defaults.
- **Workspace:** the workspace is already cloned when `install` hooks run, so they can write into it; list `WORKSPACE_DIR` in `env:`.
- **Late files:** use `startup` to edit files written after `install` hooks (such as git config, where sbx adds `core.excludesFile` and `includeIf`).
- **Shared files:** merge into files shared with dotfiles or other kits from a hook rather than `lifecycle@1` `files`. Set only your own keys, and fill preference keys only when missing.
- **Failures:** a failing hook fails the create. If the sandbox is usable without it, print what failed and how to redo it (prefixed `<kit> kit:`) and exit 0.
- **Network:** `network-policy@1` `install.allow` hosts are open only while `install` hooks run; `runtime.allow` hosts open after that. List a host needed in both phases under both.

## Versions

- Bump `version` in `config.yaml` on any change to the kit, including pin bumps (a commit `ref=` carries no version, so sbx reads it from the descriptor).
- Docker's kits are pinned by tag in [`sbxenv.example.yaml`](../sbxenv.example.yaml) and [`sbxenv.remote.yaml`](../sbxenv.remote.yaml).
- After any bump, recreate your sandboxes as described in [Upgrade](../docs/sandboxes.md#upgrade).

### Bump a pinned version

To bump chezmoi:

1. In `config.yaml`, update `args.chezmoiVersion.default` and bump `version`.
2. In `config.dockerfile`, update both `--checksum` digests to the `linux-musl_amd64` and `linux_arm64` entries from the release's `chezmoi_<ver>_checksums.txt`, after verifying it with cosign:

   ```sh
   cosign verify-blob --key chezmoi_cosign.pub \
     --bundle chezmoi_<ver>_checksums.txt.sigstore.json chezmoi_<ver>_checksums.txt
   ```

## Publish

Users download `sbxenv.remote.yaml` from `main`. It pins `kits/config` to a full commit SHA in `ref=` (the last commit that changed the kit), so kit changes reach users only when that `ref=` moves:

1. Commit the kit change. `make stale-kits` now fails because `ref=` is behind `HEAD`.
2. In a second commit, set `ref=` to `git log -1 --format=%H -- kits/config` (a commit can't contain its own SHA).
3. Push both commits together; an unpushed `ref=` breaks every create from `main`.

Apply any env-file change to both `sbxenv.example.yaml` and `sbxenv.remote.yaml`. Below the header comments they differ only in how they reference `kits/config`, which `make lint` checks.

To block pushes with a stale `ref=`, install a `pre-push` hook once per clone:

```sh
printf '#!/bin/sh\nexec make stale-kits\n' > .git/hooks/pre-push
chmod +x .git/hooks/pre-push
```
