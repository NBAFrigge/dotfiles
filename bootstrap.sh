#!/bin/sh
# dotfiles bootstrap: install packages, clone the tool repos, link configs into $HOME.
# Usage: curl -fsSL https://dots.frigge.dev/install | sh
#        sh bootstrap.sh [--update]
# Env:   DRY_RUN=1 print actions only    SKIP_PACKAGES=1 skip package install
set -eu

DOTFILES_GH_USER=NBAFrigge
TOOL_REPOS="zsh-config tmux-config nvim-config git-config kitty-config"
REPO_DIR="$HOME/.config-repos"
BACKUP_DIR="$HOME/.dotfiles-backup/$(date +%Y%m%d-%H%M%S)"
TAB=$(printf '\t')
SUDO=""; [ "$(id -u)" = 0 ] || SUDO=sudo
UPDATE=0
for arg in "$@"; do
    case "$arg" in
        --update) UPDATE=1 ;;
        *) printf 'unknown argument: %s\n' "$arg" >&2; exit 2 ;;
    esac
done

info() { printf '==> %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }
run() {
    if [ "${DRY_RUN:-0}" = 1 ]; then printf '[dry-run] %s\n' "$*"; else "$@"; fi
}

install_macos() {
    if ! command -v brew >/dev/null 2>&1; then
        info "installing Homebrew"
        if [ "${DRY_RUN:-0}" = 1 ]; then
            printf '[dry-run] NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL .../Homebrew/install/HEAD/install.sh)"\n'
        else
            NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" \
                || die "Homebrew install failed"
        fi
    else
        info "Homebrew already installed"
    fi
    for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do
        if [ -x "$b" ]; then eval "$("$b" shellenv)"; break; fi
    done
    info "installing core packages (brew)"
    run brew install git zsh tmux neovim fzf ripgrep fd node nano tree-sitter-cli </dev/null || die "core brew packages failed"
    INSTALL="brew install"
    install_optional zsh-syntax-highlighting zsh-autosuggestions zoxide eza bat dust procs btop fastfetch
    INSTALL="brew install --cask"
    install_optional kitty font-jetbrains-mono-nerd-font
}

install_linux() {
    if command -v pacman >/dev/null 2>&1; then
        PM=pacman; INSTALL="$SUDO pacman -S --needed --noconfirm"
        CORE="git zsh tmux neovim fzf ripgrep fd curl nodejs npm unzip gcc make nano"
        EXTRA="kitty zsh-syntax-highlighting zsh-autosuggestions zoxide eza bat dust procs btop fastfetch tree-sitter-cli"
    elif command -v apt-get >/dev/null 2>&1; then
        PM=apt-get; INSTALL="$SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y"
        # neovim is installed from upstream below: Debian/Ubuntu often ship one too old for LazyVim
        CORE="git zsh tmux fzf ripgrep fd-find curl nodejs npm unzip build-essential nano fontconfig"
        EXTRA="kitty zsh-syntax-highlighting zsh-autosuggestions zoxide eza bat du-dust btop fastfetch"
        run $SUDO apt-get update </dev/null || warn "apt-get update failed"
    elif command -v dnf >/dev/null 2>&1; then
        PM=dnf; INSTALL="$SUDO dnf install -y"
        CORE="git zsh tmux neovim fzf ripgrep fd-find curl nodejs npm unzip gcc make nano fontconfig"
        EXTRA="kitty zsh-syntax-highlighting zsh-autosuggestions zoxide eza bat du-dust procs btop fastfetch tree-sitter-cli"
    else
        die "no supported package manager found (pacman, apt-get, dnf)"
    fi
    if [ -n "${WAYLAND_DISPLAY:-}" ]; then EXTRA="$EXTRA wl-clipboard"; else EXTRA="$EXTRA xclip"; fi
    info "installing core packages ($PM): $CORE"
    # shellcheck disable=SC2086
    run $INSTALL $CORE </dev/null || die "core package install failed"
    # shellcheck disable=SC2086
    install_optional $EXTRA
    if [ "$PM" = apt-get ]; then  # Debian renames these binaries
        apt_alias fdfind fd
        apt_alias batcat bat
    fi
    ensure_nvim
    ensure_font
}

# Install optional packages: all at once, or one by one if that fails (a single
# missing package aborts the whole pacman/apt transaction).
install_optional() {
    info "installing extras: $*"
    # shellcheck disable=SC2086
    run $INSTALL "$@" </dev/null 2>/dev/null && return 0
    for p in "$@"; do
        # shellcheck disable=SC2086
        run $INSTALL "$p" </dev/null >/dev/null 2>&1 || warn "$p not available; install it manually"
    done
}

apt_alias() {  # $1 Debian binary name, $2 usual name
    if ! command -v "$2" >/dev/null 2>&1 && command -v "$1" >/dev/null 2>&1; then
        info "linking $1 -> /usr/local/bin/$2"
        run $SUDO ln -sf "$(command -v "$1")" "/usr/local/bin/$2"
    fi
}

# kitty.conf uses "JetBrainsMono Nerd Font". Arch packages it; elsewhere fetch it into ~/.local/share/fonts.
ensure_font() {
    if fc-list 2>/dev/null | grep -qi 'JetBrainsMono Nerd'; then info "JetBrainsMono Nerd Font present"; return 0; fi
    if [ "$PM" = pacman ]; then
        run $INSTALL ttf-jetbrains-mono-nerd </dev/null && return 0
    fi
    info "installing JetBrainsMono Nerd Font into ~/.local/share/fonts"
    fdir="$HOME/.local/share/fonts/JetBrainsMonoNerd"; tmp=$(mktemp -d)
    if run curl -fsSL -o "$tmp/font.zip" https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.zip; then
        run mkdir -p "$fdir"
        run unzip -oq "$tmp/font.zip" '*.ttf' -d "$fdir" || warn "could not unpack the font"
        command -v fc-cache >/dev/null 2>&1 && run fc-cache -f "$fdir"
    else
        warn "font download failed; install JetBrainsMono Nerd Font manually"
    fi
    rm -rf "$tmp"
}

# LazyVim needs Neovim >= 0.11. Use the distro package if it is new enough,
# otherwise install the upstream build into /opt/nvim (on PATH via /usr/local/bin).
ensure_nvim() {
    case "$(uname -m)" in
        x86_64) nv_arch=x86_64 ;;
        aarch64|arm64) nv_arch=arm64 ;;
        *) warn "no upstream Neovim build for $(uname -m); install Neovim >= 0.11 manually"; return 0 ;;
    esac
    have=$(nvim --version 2>/dev/null | sed -n 's/^NVIM v\([0-9]*\.[0-9]*\).*/\1/p' | head -1)
    if [ -n "$have" ] && { [ "${have%%.*}" -ge 1 ] || [ "${have#*.}" -ge 11 ]; }; then info "neovim $have ok"; return 0; fi
    info "installing Neovim from upstream (found: ${have:-none}, need >= 0.11)"
    tmp=$(mktemp -d)
    if ! run curl -fsSL -o "$tmp/nvim.tar.gz" "https://github.com/neovim/neovim/releases/download/stable/nvim-linux-$nv_arch.tar.gz"; then
        warn "Neovim download failed; install Neovim >= 0.11 manually"; rm -rf "$tmp"; return 0
    fi
    run $SUDO rm -rf /opt/nvim
    run $SUDO mkdir -p /opt/nvim
    run $SUDO tar -xzf "$tmp/nvim.tar.gz" -C /opt/nvim --strip-components=1
    run $SUDO ln -sf /opt/nvim/bin/nvim /usr/local/bin/nvim
    rm -rf "$tmp"
}

install_packages() {
    if [ "${SKIP_PACKAGES:-0}" = 1 ]; then info "SKIP_PACKAGES=1: skipping package install"; return 0; fi
    case "$(uname -s)" in
        Darwin) install_macos ;;
        Linux) install_linux ;;
        *) warn "unsupported OS $(uname -s): skipping package install" ;;
    esac
}

sync_repo() {
    name=$1; dir="$REPO_DIR/$name"
    url="https://github.com/$DOTFILES_GH_USER/$name.git"
    if [ -d "$dir/.git" ]; then
        info "pull $name"
        run git -C "$dir" pull --quiet --ff-only </dev/null || warn "pull failed for $name"
    else
        info "clone $name"
        run mkdir -p "$REPO_DIR"
        run git clone --quiet "$url" "$dir" </dev/null || warn "clone failed for $name"
    fi
}

link_file() {  # $1 absolute source, $2 path relative to $HOME (globals: POSIX sh has no local)
    lf_src=$1; lf_dst="$HOME/$2"
    if [ -L "$lf_dst" ]; then
        if [ "$(readlink "$lf_dst")" = "$lf_src" ]; then info "ok      ~/$2"; return 0; fi
        info "replace symlink ~/$2 (pointed elsewhere)"
        run rm "$lf_dst"
    elif [ -e "$lf_dst" ]; then
        info "backup  ~/$2 -> $BACKUP_DIR/$2"
        run mkdir -p "$(dirname "$BACKUP_DIR/$2")"
        run mv "$lf_dst" "$BACKUP_DIR/$2"
    fi
    run mkdir -p "$(dirname "$lf_dst")"
    run ln -s "$lf_src" "$lf_dst" || return 1
    info "link    ~/$2 -> $lf_src"
}

link_repo() {
    name=$1; dir="$REPO_DIR/$name"; manifest="$dir/manifest"
    if [ ! -f "$manifest" ]; then
        if [ "${DRY_RUN:-0}" = 1 ]; then info "[dry-run] $name is not cloned yet; mapping is read from its manifest after clone"; return 0; fi
        warn "$name has no manifest; skipping"; return 1
    fi
    while IFS="$TAB" read -r src dst || [ -n "$src" ]; do
        case "$src" in ''|'#'*) continue ;; esac
        [ -n "$dst" ] || continue
        case "$(basename "$src")" in manifest|README.md|.gitignore) continue ;; esac
        if [ "$src" = "." ]; then s="$dir"; else s="$dir/$src"; fi
        if [ ! -e "$s" ]; then warn "$name: $src missing in repo"; continue; fi
        link_file "$s" "$dst" || { warn "could not link ~/$dst"; continue; }
        case "$dst" in
            *.example)
                real="${dst%.example}"
                if [ -e "$HOME/$real" ] || [ -L "$HOME/$real" ]; then
                    info "keep    ~/$real (exists)"
                else
                    info "copy    template -> ~/$real (edit it)"
                    run cp "$s" "$HOME/$real" || warn "could not copy template to ~/$real"
                fi ;;
        esac
    done < "$manifest"
}

ensure_tpm() {
    # tmux.conf is linked as ~/.tmux.conf and expects plugins in ~/.tmux/plugins. TPM switches
    # to $XDG_CONFIG_HOME/tmux/plugins when $XDG_CONFIG_HOME/tmux/tmux.conf exists (and tmux
    # ignores that file once ~/.tmux.conf is there), so move a leftover one to the backup.
    xdg_tmux="${XDG_CONFIG_HOME:-$HOME/.config}/tmux/tmux.conf"
    if [ -e "$HOME/.tmux.conf" ] && [ -e "$xdg_tmux" ] && [ ! "$xdg_tmux" -ef "$HOME/.tmux.conf" ]; then
        info "backup  $xdg_tmux -> $BACKUP_DIR/xdg-tmux.conf (superseded by ~/.tmux.conf)"
        run mkdir -p "$BACKUP_DIR"
        run mv "$xdg_tmux" "$BACKUP_DIR/xdg-tmux.conf"
    fi
    tpm="$HOME/.tmux/plugins/tpm"
    if [ -d "$tpm" ]; then info "TPM present"; return 0; fi
    info "installing TPM into $tpm"
    run mkdir -p "$HOME/.tmux/plugins"
    run git clone --quiet --depth 1 https://github.com/tmux-plugins/tpm "$tpm" </dev/null || warn "TPM clone failed"
}

# Install the plugins listed in tmux.conf and reload a running tmux server, so the
# config takes effect without pressing prefix+I or restarting tmux.
# TPM's installer talks to a tmux server that has loaded tmux.conf, so start a
# throwaway one if none is running.
ensure_tmux_plugins() {
    if ! command -v tmux >/dev/null 2>&1; then warn "tmux not installed; skipping tmux plugins"; return 0; fi
    installer="$HOME/.tmux/plugins/tpm/bin/install_plugins"
    if [ ! -x "$installer" ] && [ "${DRY_RUN:-0}" != 1 ]; then warn "TPM missing; skipping tmux plugins"; return 0; fi
    tmp_session=""
    if tmux ls >/dev/null 2>&1; then
        info "reloading running tmux server"
        run tmux source-file "$HOME/.tmux.conf" || warn "could not reload tmux config"
    else
        tmp_session=dotfiles-bootstrap
        run tmux new-session -d -s "$tmp_session" </dev/null || { warn "could not start tmux; press prefix+I inside tmux"; return 0; }
    fi
    info "installing tmux plugins (TPM)"
    run "$installer" </dev/null || warn "tmux plugin install failed; retry with prefix+I inside tmux"
    ensure_fingers_binary
    if [ -n "$tmp_session" ]; then
        run tmux kill-session -t "$tmp_session" 2>/dev/null || true
    else
        run tmux source-file "$HOME/.tmux.conf" || warn "could not reload tmux config"
    fi
}

# tmux-fingers needs a compiled binary; without it, it opens an install wizard in tmux.
ensure_fingers_binary() {
    fingers="$HOME/.tmux/plugins/tmux-fingers"
    [ -d "$fingers" ] || return 0
    if command -v tmux-fingers >/dev/null 2>&1 || [ -x "$fingers/bin/tmux-fingers" ]; then return 0; fi
    case "$(uname -s)-$(uname -m)" in
        Linux-x86_64|Darwin-arm64) action=download-binary ;;
        Darwin-*) action=install-with-brew ;;
        *) warn "no tmux-fingers binary for $(uname -m); tmux will offer to build it"; return 0 ;;
    esac
    info "installing tmux-fingers binary ($action)"
    run bash "$fingers/install-wizard.sh" "$action" </dev/null >/dev/null 2>&1 \
        || warn "tmux-fingers binary install failed; tmux will offer to install it"
}

# Install the Neovim plugins at the versions pinned in lazy-lock.json ("restore",
# not "sync", so the lockfile in the nvim-config repo is not rewritten).
ensure_nvim_plugins() {
    if ! command -v nvim >/dev/null 2>&1; then warn "nvim not installed; skipping plugins"; return 0; fi
    if [ ! -e "$HOME/.config/nvim/init.lua" ] && [ "${DRY_RUN:-0}" != 1 ]; then warn "nvim config not linked; skipping plugins"; return 0; fi
    info "installing Neovim plugins (Lazy restore; first run takes a minute)"
    lock_repo="$REPO_DIR/nvim-config"; lock_clean=0
    git -C "$lock_repo" diff --quiet -- lazy-lock.json 2>/dev/null && lock_clean=1
    run nvim --headless "+Lazy! restore" +qa </dev/null >/dev/null 2>&1 \
        || warn "Neovim plugin install failed; open nvim and run :Lazy restore"
    # lazy.nvim rewrites lazy-lock.json; keep the repo clean so later "git pull --ff-only" works
    if [ "$lock_clean" = 1 ]; then run git -C "$lock_repo" checkout --quiet -- lazy-lock.json || true; fi
}

ensure_shell() {
    zsh_path=$(command -v zsh 2>/dev/null || true)
    if [ -z "$zsh_path" ]; then warn "zsh not installed; skipping shell change"; return 0; fi
    current=$(getent passwd "$(id -un)" 2>/dev/null | cut -d: -f7 || true)
    [ -n "$current" ] || current=$(dscl . -read "/Users/$(id -un)" UserShell 2>/dev/null | awk '{print $2}' || true)
    [ -n "$current" ] || current=${SHELL:-}
    if [ "$(basename "$current")" = zsh ]; then info "login shell is already zsh"; return 0; fi
    user_home=$(eval "echo ~$(id -un)")
    if [ "$HOME" != "$user_home" ]; then
        warn "HOME ($HOME) is not the login home ($user_home); not changing the shell"; return 0
    fi
    if ! grep -qxF "$zsh_path" /etc/shells 2>/dev/null; then
        info "adding $zsh_path to /etc/shells"
        run sh -c "echo '$zsh_path' | $SUDO tee -a /etc/shells >/dev/null" || { warn "could not edit /etc/shells"; return 0; }
    fi
    info "changing login shell to zsh"
    # chsh asks for the password: read it from the terminal, not from the piped script
    if (exec </dev/tty) 2>/dev/null; then tty_in=/dev/tty; else tty_in=/dev/null; fi
    run chsh -s "$zsh_path" <"$tty_in" || warn "chsh failed; run manually: chsh -s $zsh_path"
}

# Reload running kitty windows (kitty re-reads kitty.conf on SIGUSR1).
ensure_kitty_reload() {
    if command -v kitty >/dev/null 2>&1 && pgrep -x kitty >/dev/null 2>&1; then
        info "reloading running kitty"
        run pkill -USR1 -x kitty || warn "could not signal kitty"
    fi
}

# Hand the terminal to zsh so the new config is active straight away.
# Only when run from a real terminal; set DOTFILES_NO_EXEC=1 to skip.
start_zsh() {
    zsh_path=$(command -v zsh 2>/dev/null || true)
    if [ -z "$zsh_path" ] || [ "${DRY_RUN:-0}" = 1 ] || [ "${DOTFILES_NO_EXEC:-0}" = 1 ]; then return 0; fi
    if ! (exec </dev/tty) 2>/dev/null; then info "no terminal attached; open a new shell to use zsh"; return 0; fi
    info "starting zsh"
    exec "$zsh_path" -l </dev/tty >/dev/tty 2>&1 || warn "could not start zsh; open a new shell instead"
}

# Everything runs from main, called on the last line: with "curl ... | sh" the shell
# has then read the whole script before any command can consume stdin.
main() {
    info "dotfiles bootstrap (OS: $(uname -s), home: $HOME)"
    if [ "$UPDATE" = 1 ]; then info "--update: skipping package install"; else install_packages; fi
    for r in $TOOL_REPOS; do sync_repo "$r"; done
    for r in $TOOL_REPOS; do link_repo "$r" || warn "linking $r failed"; done
    ensure_tpm
    ensure_tmux_plugins
    ensure_nvim_plugins
    ensure_kitty_reload
    ensure_shell
    info "done. Backups (if any) are in $BACKUP_DIR"
    start_zsh
}

main
