#!/usr/bin/env bash
#
# arch/setup.sh — first-boot setup for a fresh Arch install, from this repo.
#
#   1. Turns on multilib (steam, lib32-*) and installs arch/packages.txt
#      (official repos with pacman, AUR with yay, bootstrapping yay if needed)
#   2. Stows the dotfiles (hypr, kitty, waybar, mako, fuzzel, ...) into $HOME
#   3. Sets up greetd + tuigreet as a minimal login screen launching Hyprland
#   4. Wires gnome-keyring into PAM so it unlocks at login
#   5. Enables system/user services, libvirt group, zram, home folders
#
# Expected location (hyprpaper.conf points at the wallpapers here):
#   ~/Documents/repos/dotfiles/arch/setup.sh
#
# Usage:
#   ./arch/setup.sh
#   DRY_RUN=1 ./arch/setup.sh     # print what would happen, change nothing
#
# Run as your normal user (NOT root). It calls sudo when it needs to.

set -euo pipefail

# ─── Paths & config ────────────────────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(dirname "$SCRIPT_DIR")"
PACKAGES_FILE="$SCRIPT_DIR/packages.txt"
EXPECTED_REPO_DIR="$HOME/Documents/repos/dotfiles"
DRY_RUN="${DRY_RUN:-0}"

# Top-level folders in the repo that are NOT stow packages.
STOW_IGNORE=(arch wallpapers .git .github)

# Needed by this script even if someone trims packages.txt.
BASE_PKGS=(base-devel git stow greetd greetd-tuigreet gnome-keyring libsecret)
FAILED_AUR=()

# ─── Helpers ───────────────────────────────────────────────────────────────
c_blue=$'\e[1;34m'; c_green=$'\e[1;32m'; c_yellow=$'\e[1;33m'; c_red=$'\e[1;31m'; c_off=$'\e[0m'
step() { printf '\n%s==>%s %s\n' "$c_blue" "$c_off" "$*"; }
ok()   { printf '  %s✓%s %s\n' "$c_green" "$c_off" "$*"; }
warn() { printf '  %s!%s %s\n' "$c_yellow" "$c_off" "$*"; }
die()  { printf '%sERROR:%s %s\n' "$c_red" "$c_off" "$*" >&2; exit 1; }

run() {
  if [[ "$DRY_RUN" == 1 ]]; then printf '  [dry-run] %s\n' "$*"; else "$@"; fi
}

# Write stdin to a root-owned file (honours DRY_RUN).
write_root() {
  if [[ "$DRY_RUN" == 1 ]]; then
    printf '  [dry-run] would write %s:\n' "$1"; sed 's/^/    /'
  else
    sudo tee "$1" >/dev/null
  fi
}

unit_exists() {  # unit_exists <unit> [--user]
  local scope=(); [[ "${2:-}" == "--user" ]] && scope=(--user)
  systemctl "${scope[@]}" list-unit-files "$1" 2>/dev/null | grep -q "^$1"
}

enable_system() {
  local u
  for u in "$@"; do
    unit_exists "$u" && run sudo systemctl enable "$u" && ok "enabled $u"
  done
  return 0
}

enable_user() {
  local u
  for u in "$@"; do
    unit_exists "$u" --user && run systemctl --user enable "$u" && ok "enabled (user) $u"
  done
  return 0
}

# ─── Pre-flight ────────────────────────────────────────────────────────────
[[ $EUID -eq 0 ]] && die "Run this as your normal user, not root. It uses sudo when needed."
command -v pacman &>/dev/null || die "pacman not found — this script is for Arch Linux."
[[ -f "$PACKAGES_FILE" ]] || die "Package list not found: $PACKAGES_FILE"

if [[ "$(realpath "$REPO_DIR")" != "$(realpath -m "$EXPECTED_REPO_DIR")" ]]; then
  warn "Repo is at $REPO_DIR, but hyprpaper.conf expects $EXPECTED_REPO_DIR."
  warn "Wallpapers won't load unless you move the repo there (or edit hyprpaper.conf)."
fi

step "Checking sudo"
sudo -v
while true; do sudo -n true; sleep 50; kill -0 "$$" 2>/dev/null || exit; done 2>/dev/null &
SUDO_KEEPALIVE=$!
trap 'kill $SUDO_KEEPALIVE 2>/dev/null || true' EXIT

# ─── 1. Packages ───────────────────────────────────────────────────────────
step "Enabling multilib (needed for steam and lib32-*)"
if grep -q '^\[multilib\]' /etc/pacman.conf; then
  ok "already enabled"
else
  run sudo cp /etc/pacman.conf /etc/pacman.conf.bak
  # Uncomment the [multilib] header and the Include line right after it.
  run sudo sed -i '/^#\[multilib\]/{s/^#//;n;s/^#//}' /etc/pacman.conf
  ok "enabled (backup at /etc/pacman.conf.bak)"
fi

step "Reading $PACKAGES_FILE"
# Strip comments and blank lines, allow several names per line, and drop
# *-debug packages (makepkg byproducts like yay-bin-debug, not installable).
mapfile -t ALL_PKGS < <(
  { printf '%s\n' "${BASE_PKGS[@]}"; sed -e 's/#.*//' "$PACKAGES_FILE" | tr -s ' \t' '\n'; } \
  | sed '/^$/d' | grep -v -- '-debug$' | sort -u
)
ok "${#ALL_PKGS[@]} packages"

step "Updating system"
run sudo pacman -Syu --noconfirm

REPO_PKGS=(); AUR_PKGS=()
for p in "${ALL_PKGS[@]}"; do
  if pacman -Si "$p" &>/dev/null || pacman -Sg "$p" &>/dev/null; then
    REPO_PKGS+=("$p")
  else
    AUR_PKGS+=("$p")
  fi
done

step "Installing ${#REPO_PKGS[@]} repo packages"
run sudo pacman -S --needed --noconfirm "${REPO_PKGS[@]}"

if ! command -v yay &>/dev/null; then
  step "Bootstrapping yay from the AUR"
  tmp="$(mktemp -d)"
  run git clone https://aur.archlinux.org/yay-bin.git "$tmp/yay-bin"
  if [[ "$DRY_RUN" != 1 ]]; then (cd "$tmp/yay-bin" && makepkg -si --noconfirm); fi
  rm -rf "$tmp"
fi

if (( ${#AUR_PKGS[@]} )); then
  step "Installing ${#AUR_PKGS[@]} AUR packages: ${AUR_PKGS[*]}"
  # One package at a time so a single failure (e.g. a missing PGP key)
  # doesn't block the rest. Failures are listed at the end.
  for p in "${AUR_PKGS[@]}"; do
    run yay -S --needed --noconfirm --pgpfetch "$p" || FAILED_AUR+=("$p")
  done
fi

# ─── 2. Dotfiles (stow) ────────────────────────────────────────────────────
step "Stowing dotfiles into $HOME"
BACKUP_DIR="$HOME/.dotfiles-backup/$(date +%Y%m%d-%H%M%S)"
mapfile -t STOW_PKGS < <(
  find "$REPO_DIR" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort \
  | grep -vxF -f <(printf '%s\n' "${STOW_IGNORE[@]}")
)

for pkg in "${STOW_PKGS[@]}"; do
  # Move aside any real file that would block the symlink (e.g. a default
  # config an app generated on first launch). Never touch existing symlinks.
  while IFS= read -r -d '' f; do
    rel="${f#"$REPO_DIR/$pkg/"}"
    target="$HOME/$rel"
    if [[ -e "$target" && ! -L "$target" ]]; then
      run mkdir -p "$BACKUP_DIR/$(dirname "$rel")"
      run mv "$target" "$BACKUP_DIR/$rel"
      warn "moved existing ~/$rel to $BACKUP_DIR"
    fi
  done < <(find "$REPO_DIR/$pkg" -type f -print0)

  # --target overrides the hardcoded /home/tj in .stowrc, so this also
  # works under a different username.
  run stow --dir="$REPO_DIR" --target="$HOME" --restow "$pkg" && ok "$pkg"
done

# ─── 3. greetd + tuigreet ──────────────────────────────────────────────────
step "Configuring greetd"
# Newer Hyprland ships a start-hyprland wrapper; fall back to the binary.
if command -v start-hyprland &>/dev/null; then SESSION_CMD="start-hyprland"; else SESSION_CMD="Hyprland"; fi

GREETD_CONF=/etc/greetd/config.toml
[[ -f "$GREETD_CONF" && ! -f "$GREETD_CONF.bak" ]] && run sudo cp "$GREETD_CONF" "$GREETD_CONF.bak"
write_root "$GREETD_CONF" <<EOF
[terminal]
vt = 1

[default_session]
command = "tuigreet --time --remember --remember-session --asterisks --cmd $SESSION_CMD"
user = "greeter"
EOF
ok "login screen launches $SESSION_CMD"

run sudo install -d -o greeter -g greeter -m 0755 /var/cache/tuigreet

for dm in gdm sddm lightdm lxdm ly; do
  if systemctl is-enabled "$dm.service" &>/dev/null; then
    run sudo systemctl disable "$dm.service" && warn "disabled $dm"
  fi
done
run sudo systemctl enable greetd.service && ok "enabled greetd"

# ─── 4. gnome-keyring via PAM ──────────────────────────────────────────────
step "Unlocking gnome-keyring at login"
PAM_FILE=/etc/pam.d/greetd
[[ -f "$PAM_FILE" ]] || die "$PAM_FILE missing — is greetd installed?"

if grep -q pam_gnome_keyring.so "$PAM_FILE"; then
  ok "greetd PAM already configured"
else
  run sudo cp "$PAM_FILE" "$PAM_FILE.bak"
  if [[ "$DRY_RUN" != 1 ]]; then
    last_auth=$(grep -n '^auth' "$PAM_FILE" | tail -1 | cut -d: -f1)
    sudo sed -i "${last_auth}a auth       optional     pam_gnome_keyring.so" "$PAM_FILE"
    echo "session    optional     pam_gnome_keyring.so auto_start" | sudo tee -a "$PAM_FILE" >/dev/null
  fi
  ok "added pam_gnome_keyring.so to $PAM_FILE"
fi

if ! grep -q pam_gnome_keyring.so /etc/pam.d/passwd; then
  run sudo cp /etc/pam.d/passwd /etc/pam.d/passwd.bak
  echo "password   optional     pam_gnome_keyring.so" | write_root /etc/pam.d/passwd.new
  if [[ "$DRY_RUN" != 1 ]]; then
    sudo sh -c 'cat /etc/pam.d/passwd.new >> /etc/pam.d/passwd && rm /etc/pam.d/passwd.new'
  fi
  ok "keyring password follows login password changes"
fi

ENV_DIR="$HOME/.config/environment.d"
if [[ ! -f "$ENV_DIR/ssh-agent.conf" ]]; then
  run mkdir -p "$ENV_DIR"
  if [[ "$DRY_RUN" != 1 ]]; then
    # shellcheck disable=SC2016  # literal, expanded by systemd
    echo 'SSH_AUTH_SOCK=${XDG_RUNTIME_DIR}/gcr/ssh' > "$ENV_DIR/ssh-agent.conf"
  fi
  ok "SSH_AUTH_SOCK -> keyring SSH agent (for systemd user services)"
fi

# ─── 5. Services & system bits ─────────────────────────────────────────────
step "Enabling system services"
enable_system \
  NetworkManager.service \
  bluetooth.service \
  fstrim.timer \
  systemd-timesyncd.service \
  libvirtd.socket \
  virtlogd.socket

step "Enabling user services"
enable_user \
  gnome-keyring-daemon.socket \
  gcr-ssh-agent.socket \
  pipewire.socket pipewire-pulse.socket wireplumber.service \
  hyprpolkitagent.service

step "Groups"
if getent group libvirt &>/dev/null && ! id -nG "$USER" | grep -qw libvirt; then
  run sudo usermod -aG libvirt "$USER" && ok "added $USER to libvirt (virt-manager without a password prompt)"
else
  ok "nothing to do"
fi

step "zram swap"
if [[ -f /etc/systemd/zram-generator.conf ]]; then
  ok "already configured"
else
  write_root /etc/systemd/zram-generator.conf <<'EOF'
[zram0]
zram-size = min(ram / 2, 8192)
compression-algorithm = zstd
EOF
  ok "zram0: half of RAM (max 8 GB), zstd — active after reboot"
fi

step "Home folders (Documents, Downloads, ...)"
run xdg-user-dirs-update && ok "done"

# ─── Done ──────────────────────────────────────────────────────────────────
step "All done"
if (( ${#FAILED_AUR[@]} )); then
  warn "These AUR packages failed — retry with: yay -S ${FAILED_AUR[*]}"
fi
cat <<EOF
  • Reboot to land on the tuigreet login screen (F3 picks another session).
  • The keyring unlocks automatically only if its password matches your login
    password. If asked to create one on first login, use your login password.
  • Backups of anything changed end in .bak (/etc/greetd, /etc/pam.d,
    /etc/pacman.conf); displaced dotfiles are in ~/.dotfiles-backup/.
EOF
