# AGENTS.md

- Read [kits/README.md](kits/README.md) before editing or bumping a kit.
- Use the plain sbx CLI, no wrappers. Before adding a kit, file or arg, check that sbx or the base image doesn't already provide it.
- Settle facts from upstream source, not prose or memory: sandbox-kit-spec's `spec/` and `resolve/` for sbx. Validate descriptors with the `spec` package.
- The agent shell can't reach the Docker or sbx sockets, so ask the user to run what needs them. For a full kit check, `! sbx kit validate <path>` (`--offline` rejects v3 source kits). To test a create, write `.git/e2e-test.sh` around `sbx env run --force --detach` and ask for `! bash <absolute path>`. Only a fresh create with the user's real dotfiles, then a stop/start, proves a hook.
- Commit nothing personal (names, emails, `/Users/…`). After changing `sbxenv.example.yaml`, remind the user to update `~/.sbxenv.yaml` with `scripts/sbxenv-update.sh`. Run `make lint` before committing.
