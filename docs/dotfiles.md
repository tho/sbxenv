# Dotfiles

Set the `dotfiles` arg under `kits/config` in `~/.sbxenv.yaml` to your dotfiles repo (for example, `you/dotfiles`). Each new sandbox runs `chezmoi init --apply` on that repo at create.

The value can be an `https://` URL or any shorthand chezmoi expands to one: `user`, `user/repo`, `sr.ht/~user[/repo]`, or `site/user[/repo]` (such as `gitlab.com/user/repo`).

During the apply, the sandbox can reach GitHub and the apt sources (`deb.debian.org` and `dhi.io`). The apt sources stay open afterwards. To reach another forge or download host, [allow it](#allow-more-hosts).

## Allow more hosts

`~/.sbxenv.yaml` has no field for network hosts. To allow extra hosts per environment, add a local egress kit:

1. Create a directory outside any repo, such as `~/.config/sbxenv/egress`, with `egress.yaml` inside (the filename must match the directory name):

   ```yaml
   # syntax=docker/sandbox-kit:3
   schemaVersion: "3"
   displayName: My egress
   description: Hosts my dotfiles and tools need
   kind: mixin
   # Bump on any change so `sbx env plan` shows the kit as changed.
   version: "1.0.0"
   capabilities:
     - type: com.docker.sandbox/network-policy@1
       config:
         # Open only while install hooks run (including dotfiles apply).
         install:
           allow:
             - example.com
         # Open while the sandbox runs (e.g. for tool self-updates).
         runtime:
           allow:
             - example.com
   ```

2. Replace `example.com` with your hosts (`*.example.com` and `example.com:443` also work). Drop `runtime` if the hosts are only needed during install.
3. In `~/.sbxenv.yaml`, uncomment `/absolute/path/to/egress` under `kits:` and set it to the directory's absolute path (`~` is not expanded).
4. Create a new sandbox; existing sandboxes keep their allow lists until you [recreate](sandboxes.md#recreate) them.

To allow a host without a kit, run `sbx policy allow network <host>` (applies to every sandbox; add `--sandbox <name>` for one running sandbox).

## Writing dotfiles for the sandbox

- **Unattended apply:** `chezmoi` runs with `--promptDefaults --no-tty --force`, so every prompt in `.chezmoi.toml.tmpl` needs a default.
- **Git identity first:** your host git `user.name` and `user.email` are set before the apply, so prompts can default to `git config --global user.name` and `user.email`.
- **Agent settings:** the agent mixins write their config before the apply; merge your changes with `modify_` scripts rather than overwriting them.
- **Session directories:** don't manage the directories kept on the host by the [session kits](sandboxes.md#recreate). They are symlinks, and create fails if one is already a nonempty directory.
- **Runs once from the clone:** the apply runs once at create from the workspace clone, so `.chezmoi.commandDir` is the workspace (useful for scripts writing project-level config like `.claude/settings.local.json`). Nothing reruns on later boots; run `chezmoi apply` manually if needed.
