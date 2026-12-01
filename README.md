# dotfiles

Bootstrap for my development environment on macOS and Linux (Arch, Debian/Ubuntu, Fedora).
The configs live in their own repos under [NBAFrigge](https://github.com/NBAFrigge):

| Repo | Links into $HOME |
| --- | --- |
| `zsh-config` | `.zshrc`, `.zshrc.local.example` |
| `tmux-config` | `.tmux.conf` |
| `nvim-config` | `.config/nvim` (whole repo) |
| `git-config` | `.gitconfig`, `.gitconfig.local.example`, `.config/git/ignore` |
| `kitty-config` | `.config/kitty/kitty.conf` |

Each tool repo has a `manifest` file (`source<TAB>target`, relative to $HOME) that the bootstrap reads.

## Install

```sh
curl -fsSL https://dots.frigge.dev/install | sh
```

What it does:

1. Installs packages (Homebrew on macOS; pacman, apt-get or dnf on Linux):
   - core (required): git, zsh, tmux, Neovim >= 0.11 (upstream build if the distro's is older), fzf, ripgrep, fd, node/npm, a C compiler, nano
   - extras (optional, skipped with a warning if unavailable): kitty, JetBrainsMono Nerd Font, zsh-syntax-highlighting,
     zsh-autosuggestions, zoxide, eza, bat, dust, procs, btop, fastfetch, tree-sitter-cli, wl-clipboard/xclip
2. Clones each tool repo into `~/.config-repos/<name>` (or pulls it if already there).
3. Symlinks the files from each manifest. An existing file is moved to `~/.dotfiles-backup/<timestamp>/`, never deleted.
4. Copies `*.example` templates to their real names (`.zshrc.local`, `.gitconfig.local`) only if those do not exist.
5. Installs TPM and the tmux plugins (plus the tmux-fingers binary), and reloads a running tmux.
6. Installs the Neovim plugins at the versions in `lazy-lock.json` (Mason tools install on first `nvim` start).
7. Reloads running kitty, switches the login shell to zsh and starts zsh (`DOTFILES_NO_EXEC=1` to skip the last step).

Options:

- `sh bootstrap.sh --update`: pull all repos, relink, skip package install.
- `DRY_RUN=1 sh bootstrap.sh`: print the actions without running them.
- `SKIP_PACKAGES=1 sh bootstrap.sh`: skip package installation.

Machine-specific settings go in `~/.zshrc.local` and `~/.gitconfig.local`; they are not in any repo.
