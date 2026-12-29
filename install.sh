#!/usr/bin/env bash
#
# Sets up a fresh Arch install from this repo.
#
#   ./install.sh
#
# Run it as your normal user, not with sudo. It is safe to run again: every step
# checks whether its job is already done before changing anything.

# -e  stop when a command fails        -u  stop on a variable that isn't set
# -o pipefail  a pipeline fails if any part of it fails
set -euo pipefail

# The folder this script is in, so it works from anywhere
DOTFILES="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BACKUP="$HOME/.dotfiles-backup/$(date +%Y%m%d-%H%M%S)"

STOW_PACKAGES=(hypr waybar kitty mako fuzzel)
PROBLEMS=()   # things that went wrong but shouldn't stop everything else

# ---------------------------------------------------------------- helpers ----

step() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
info() { printf '    %s\n' "$*"; }
problem() { printf '    \033[31m!! %s\033[0m\n' "$*"; PROBLEMS+=("$*"); }

have() { command -v "$1" >/dev/null 2>&1; }

# Laptops have a battery. The VM and the desktop don't.
is_laptop() { compgen -G '/sys/class/power_supply/BAT*' >/dev/null; }

# Print a package list without comments and blank lines
read_list() { sed -e 's/#.*//' -e 's/[[:space:]]//g' -e '/^$/d' "$1"; }

# Copy system/<path> to /<path>, owned by root, only if it's different.
# The original is kept once as <path>.orig
install_system_file() {
    local path="$1" mode="${2:-644}"
    local src="$DOTFILES/system$path"

    if sudo cmp -s "$src" "$path"; then
        info "$path is already up to date"
        return
    fi
    if sudo test -f "$path" && ! sudo test -f "$path.orig"; then
        sudo cp -a "$path" "$path.orig"
    fi
    sudo install -D -o root -g root -m "$mode" "$src" "$path"
    info "Installed $path"
}

enable_service() {
    if systemctl is-enabled --quiet "$1" 2>/dev/null; then
        info "$1 is already on"
    elif sudo systemctl enable --quiet "$1"; then
        info "Turned on $1"
    else
        problem "Could not turn on $1"
    fi
}

# ------------------------------------------------------------------ steps ----

check_system() {
    step "Checking this machine"
    if [[ $EUID -eq 0 ]]; then
        echo "Run this as your normal user, not as root or with sudo." >&2
        exit 1
    fi
    if ! have pacman; then
        echo "This script is for Arch Linux." >&2
        exit 1
    fi
    sudo -v   # ask for the password now

    # Keep sudo alive while long installs run, and stop when the script ends
    while sleep 60; do sudo -n true 2>/dev/null || exit; done &
    SUDO_KEEPALIVE=$!
    trap 'kill "$SUDO_KEEPALIVE" 2>/dev/null || true' EXIT

    if is_laptop; then info "Laptop"; else info "Not a laptop, skipping the laptop steps"; fi
}

update_system() {
    step "Updating the system"
    sudo pacman -Syu --noconfirm --needed base-devel git
}

install_yay() {
    step "yay"
    if have yay; then
        info "Already installed"
        return
    fi
    local dir
    dir="$(mktemp -d)"
    git clone --depth 1 https://aur.archlinux.org/yay-bin.git "$dir/yay-bin"
    (cd "$dir/yay-bin" && makepkg -si --noconfirm)
    rm -rf "$dir"
}

# 1Password and Spotify sign their downloads. Without these keys the build stops.
import_key() {
    local fingerprint="$1" url="$2"
    if gpg --list-keys "$fingerprint" >/dev/null 2>&1; then
        info "Already have key ${fingerprint: -16}"
    elif curl -fsSL "$url" | gpg --quiet --import; then
        info "Imported key ${fingerprint: -16}"
    else
        problem "Could not import the key from $url"
    fi
}

import_keys() {
    step "Signing keys"
    import_key 3FEF9748469ADBE15DA7CA80AC2D62742012EA22 \
        https://downloads.1password.com/linux/keys/1password.asc
    import_key E1096BCBFF6D418796DE78515384CE82BA52C83A \
        https://download.spotify.com/debian/pubkey_5384CE82BA52C83A.gpg
}

install_packages() {
    step "Packages"
    local lists=("$DOTFILES/packages.txt")
    if is_laptop; then lists+=("$DOTFILES/packages-laptop.txt"); fi

    # Sort what's missing into official and AUR packages
    local list pkg official=() aur=()
    for list in "${lists[@]}"; do
        while read -r pkg; do
            if pacman -Qq "$pkg" >/dev/null 2>&1; then
                continue                                  # already installed
            elif pacman -Si "$pkg" >/dev/null 2>&1; then
                official+=("$pkg")
            else
                aur+=("$pkg")
            fi
        done < <(read_list "$list")
    done

    if (( ${#official[@]} + ${#aur[@]} == 0 )); then
        info "Everything is already installed"
        return
    fi

    if (( ${#official[@]} > 0 )); then
        info "Official: ${official[*]}"
        sudo pacman -S --needed --noconfirm "${official[@]}"
    fi

    # One at a time, so one broken AUR package doesn't block the rest.
    # This skips yay's "show me the build file" questions. For anything new you
    # add from the AUR, run plain `yay -S name` once and read it first.
    for pkg in "${aur[@]}"; do
        info "AUR: $pkg"
        yay -S --needed --noconfirm "$pkg" </dev/null || problem "Could not install $pkg"
    done
}

# Real files in the way get moved to a backup folder. Links are left alone.
back_up_conflicts() {
    local pkg file target
    for pkg in "${STOW_PACKAGES[@]}"; do
        while IFS= read -r -d '' file; do
            target="$HOME/${file#"$DOTFILES/$pkg/"}"
            if [[ -e $target && ! -L $target && ! $target -ef $file ]]; then
                mkdir -p "$BACKUP/$(dirname "${target#"$HOME/"}")"
                mv "$target" "$BACKUP/${target#"$HOME/"}"
                info "Moved your old ${target/#$HOME/\~} to ${BACKUP/#$HOME/\~}"
            fi
        done < <(find "$DOTFILES/$pkg" -type f -print0)
    done
}

link_configs() {
    step "Linking configs"
    back_up_conflicts
    # --no-folding links files one by one, so ~/.config stays a real folder
    stow --dir="$DOTFILES" --target="$HOME" --no-folding --restow "${STOW_PACKAGES[@]}"
    info "Linked: ${STOW_PACKAGES[*]}"
}

setup_login_screen() {
    step "Login screen"
    if ! have tuigreet || ! have start-hyprland; then
        problem "greetd, tuigreet or Hyprland is missing, so the login screen was left alone"
        return
    fi
    install_system_file /etc/greetd/config.toml
    enable_service greetd.service
}

# Unlocks saved logins with the password you type at the login screen.
# The - at the start of each line means "skip this if the module is missing",
# so a problem with the keyring can't lock you out.
setup_keyring() {
    step "Keyring"
    local pam=/etc/pam.d/greetd
    if [[ ! -f $pam ]]; then
        problem "$pam is missing, so the keyring was not set up"
    elif grep -q pam_gnome_keyring.so "$pam"; then
        info "Already set up"
    else
        sudo cp -a "$pam" "$pam.orig"
        printf '%s\n' \
            '-auth      optional     pam_gnome_keyring.so' \
            '-session   optional     pam_gnome_keyring.so auto_start' |
            sudo tee -a "$pam" >/dev/null
        info "Added to $pam"
    fi
}

setup_1password() {
    step "1Password in Zen"
    install_system_file /etc/1password/custom_allowed_browsers 755
}

setup_zram() {
    step "Compressed memory"
    if [[ -f /etc/systemd/zram-generator.conf ]]; then
        info "Already set up"
    else
        install_system_file /etc/systemd/zram-generator.conf
    fi
}

setup_firewall() {
    step "Firewall"
    if sudo ufw status 2>/dev/null | grep -q '^Status: active'; then
        info "Already on"
        return
    fi
    sudo ufw default deny incoming >/dev/null
    sudo ufw default allow outgoing >/dev/null
    # Only on machines you SSH into, like the VM. Must come before turning it on.
    if systemctl is-enabled --quiet sshd.service 2>/dev/null; then
        sudo ufw allow ssh >/dev/null
        info "SSH is allowed in"
    fi
    # After a kernel update this can't start until the next reboot, so mark it
    # as on and let it start then.
    if ! sudo ufw --force enable >/dev/null 2>&1; then
        sudo sed -i 's/^ENABLED=.*/ENABLED=yes/' /etc/ufw/ufw.conf
        info "Will start after a reboot"
    fi
    enable_service ufw.service
}

setup_services() {
    step "Services"
    enable_service NetworkManager.service
    enable_service bluetooth.service
    enable_service fstrim.timer      # weekly SSD upkeep
    enable_service paccache.timer    # weekly clean-up of old package downloads
}

setup_laptop() {
    is_laptop || return 0
    step "Laptop"
    enable_service power-profiles-daemon.service
    install_system_file /etc/systemd/logind.conf.d/lid.conf
}

# gsettings needs a user session. Over plain SSH there may not be one.
set_gnome_setting() {
    if [[ -n ${DBUS_SESSION_BUS_ADDRESS:-} ]]; then
        gsettings set "$@"
    else
        dbus-run-session -- gsettings set "$@"
    fi
}

setup_user_settings() {
    step "Dark theme, folders and default apps"
    set_gnome_setting org.gnome.desktop.interface color-scheme prefer-dark ||
        problem "Could not set the dark theme"
    set_gnome_setting org.gnome.desktop.interface gtk-theme Adwaita-dark ||
        problem "Could not set the GTK theme"

    xdg-user-dirs-update || problem "Could not create the standard folders"

    local type
    for type in x-scheme-handler/http x-scheme-handler/https text/html; do
        xdg-mime default zen.desktop "$type" || problem "Could not make Zen the default for $type"
    done
    xdg-mime default thunar.desktop inode/directory || problem "Could not make Thunar the default"
    info "Done"
}

finish() {
    step "Finished"
    if (( ${#PROBLEMS[@]} > 0 )); then
        info "These need a look. Fix them and run the script again:"
        printf '      - %s\n' "${PROBLEMS[@]}"
    else
        info "No problems"
    fi
    if [[ -z "$(git config --global user.email || true)" ]]; then
        info "Git doesn't know who you are yet. Set user.name and user.email."
    fi
    info "Now reboot. The rest of the first-day steps are in README.md."
}

main() {
    check_system
    update_system
    install_yay
    import_keys
    install_packages
    link_configs
    setup_login_screen
    setup_keyring
    setup_1password
    setup_zram
    setup_firewall
    setup_services
    setup_laptop
    setup_user_settings
    finish
}

main "$@"
