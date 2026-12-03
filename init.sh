#!/usr/bin/env bash
# =============================================================================
# init.sh - WSL2 / Ubuntu 26.04 LTS bootstrap
#
# Installs: base packages, your DEPENDENCIES table, Neovim (from apt),
#           Oh My Posh, chezmoi (+ your dotfiles), TPM, Miniconda or Miniforge.
#
# Usage:  ./init.sh [options]
#   --skip-upgrade            don't run apt full-upgrade
#   --skip-deps               don't install the DEPENDENCIES table
#   --skip-conda              don't install conda
#   --conda-flavor <name>     miniconda (default) | miniforge
#   --skip-plugins            don't pre-install tmux / nvim plugins
#   --dotfiles <url>          dotfiles repo (default: sicksociety/dotfiles)
#   -h, --help                show this help
#
# Safe to re-run: every step checks current state first.
# =============================================================================
set -Eeuo pipefail

ORIG_ARGS=("$@")

# ----------------------------- defaults / flags ------------------------------
SKIP_UPGRADE=0
SKIP_DEPS=0
SKIP_CONDA=0
SKIP_PLUGINS=0
CONDA_FLAVOR="miniconda"
DOTFILES_REPO="https://github.com/sicksociety/dotfiles.git"

# ----------------------------- dependency table ------------------------------
# Your tool list. Append one row per tool whenever you install something new,
# and the next fresh install picks it up. Rows run top to bottom, so put a
# row that provides a tool (e.g. "apt|pipx") above rows that need it.
#
# Row format (pipe-separated):   METHOD|NAME|CHECK|COMMAND
#   METHOD   apt    apt package                               (installed as root)
#            snap   snap package; flags allowed in NAME, e.g. "code --classic"
#            npm    global npm package, installed into ~/.local   (needs npm)
#            pipx   Python CLI app via pipx                      (needs pipx)
#            cargo  Rust crate via `cargo install`               (needs cargo)
#            cmd    custom shell command, run as your user
#            rcmd   custom shell command, run as root
#   NAME     package name (for cmd/rcmd: just a label)
#   CHECK    optional - command that exists once installed, used to skip
#            re-installs. Defaults to NAME. (apt rows check dpkg instead.)
#   COMMAND  only for cmd/rcmd - may itself contain pipes.
#
# Examples (uncomment / copy as needed):
#   "apt|htop"
#   "apt|bat|batcat"
#   "apt|pipx"
#   "pipx|httpie|http"
#   "npm|prettier"
#   "snap|code --classic|code"
#   "cargo|eza"
#   "cmd|starship|starship|curl -fsSL https://starship.rs/install.sh | sh -s -- -y -b \"\$HOME/.local/bin\""
DEPENDENCIES=(
  "apt|btop"
  "apt|tealdeer"
  "apt|7zip"
  "apt|bind9-dnsutils"
  "apt|bat"

)

usage() { sed -n '2,/^# ====.*$/{/^# ====/!p}' "$0" | sed 's/^# \{0,1\}//'; }

while [[ $# -gt 0 ]]; do
  case "$1" in
  --skip-upgrade) SKIP_UPGRADE=1 ;;
  --skip-deps) SKIP_DEPS=1 ;;
  --skip-conda) SKIP_CONDA=1 ;;
  --skip-plugins) SKIP_PLUGINS=1 ;;
  --conda-flavor)
    CONDA_FLAVOR="${2:?--conda-flavor needs a value}"
    shift
    ;;
  --dotfiles)
    DOTFILES_REPO="${2:?--dotfiles needs a URL}"
    shift
    ;;
  -h | --help)
    usage
    exit 0
    ;;
  *)
    echo "Unknown option: $1" >&2
    usage
    exit 1
    ;;
  esac
  shift
done

[[ "$CONDA_FLAVOR" =~ ^(miniconda|miniforge)$ ]] || {
  echo "Invalid --conda-flavor: $CONDA_FLAVOR" >&2
  exit 1
}

# ------------------------------ escalate to root -----------------------------
# No `sudo -E` needed: we only rely on SUDO_USER, and avoiding -E keeps this
# working with both classic sudo and sudo-rs.
if [[ $EUID -ne 0 ]]; then
  echo "This script needs root privileges. Re-running with sudo..."
  exec sudo bash "$0" "${ORIG_ARGS[@]}"
fi

# ------------------------------ helpers --------------------------------------
LOG_FILE="/var/log/linux-init.log"
exec > >(tee -a "$LOG_FILE") 2>&1

STEP=0
TOTAL_STEPS=11
step() {
  STEP=$((STEP + 1))
  printf '\n[%d/%d] %s\n' "$STEP" "$TOTAL_STEPS" "$*"
}
info() { printf '  - %s\n' "$*"; }
warn() { printf '  ! WARNING: %s\n' "$*" >&2; }
die() {
  printf '  x ERROR: %s\n' "$*" >&2
  exit 1
}

trap 'rc=$?; printf "\n  x Failed (exit %s) at line %s: %s\n  Log: %s\n" "$rc" "$LINENO" "$BASH_COMMAND" "$LOG_FILE" >&2' ERR

WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

# ------------------------------ resolve user ---------------------------------
ACTUAL_USER="${SUDO_USER:-}"
if [[ -z "$ACTUAL_USER" || "$ACTUAL_USER" == "root" ]]; then
  die "Run this as your normal user (it will call sudo itself), not as a root login."
fi
ACTUAL_HOME="$(getent passwd "$ACTUAL_USER" | cut -d: -f6)"
[[ -d "$ACTUAL_HOME" ]] || die "Home directory for $ACTUAL_USER not found."
ACTUAL_GROUP="$(id -gn "$ACTUAL_USER")"

# Run a command as the real user with a sane HOME/PATH.
as_user() {
  runuser -u "$ACTUAL_USER" -- env HOME="$ACTUAL_HOME" \
    PATH="$ACTUAL_HOME/.local/bin:/usr/local/bin:/usr/bin:/bin" "$@"
}

export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a # don't prompt about restarting services

echo "=== WSL Configuration Recovery Script ==="
echo "User: $ACTUAL_USER   Home: $ACTUAL_HOME   Log: $LOG_FILE"

# ------------------------------ [1] preflight --------------------------------
step "Preflight checks..."

# shellcheck disable=SC1091
. /etc/os-release
if [[ "${ID:-}" != "ubuntu" ]]; then
  warn "Not Ubuntu (found: ${PRETTY_NAME:-unknown}); apt steps may fail."
elif [[ "${VERSION_ID:-}" != "26.04" ]]; then
  warn "Targeting Ubuntu 26.04 LTS, found ${VERSION_ID:-?}. Continuing anyway."
else
  info "Ubuntu 26.04 LTS detected"
fi

IS_WSL=0
if grep -qiE 'microsoft|wsl' /proc/version 2>/dev/null; then
  IS_WSL=1
  info "Running inside WSL"
  if ! grep -qsE '^\s*systemd\s*=\s*true' /etc/wsl.conf; then
    warn "systemd is not enabled in /etc/wsl.conf (optional: add [boot] systemd=true, then 'wsl --shutdown')."
  fi
fi

case "$(uname -m)" in
x86_64) CONDA_ARCH="x86_64" ;;
aarch64 | arm64) CONDA_ARCH="aarch64" ;;
*) die "Unsupported architecture: $(uname -m)" ;;
esac

curl -fsSI --max-time 15 https://github.com >/dev/null ||
  die "No network access to github.com (check WSL networking / proxy / DNS)."
info "Network OK"

# ------------------------------ [2] apt --------------------------------------
step "Updating system packages..."
apt-get update
if [[ $SKIP_UPGRADE -eq 0 ]]; then
  apt-get -y -o Dpkg::Options::=--force-confold full-upgrade
else
  info "Skipping upgrade (--skip-upgrade)"
fi

apt-get install -y --no-install-recommends \
  ca-certificates gnupg \
  unzip zip tmux git curl wget build-essential \
  ripgrep fd-find fzf jq tree locales

# Neovim plugins (telescope etc.) expect `fd`; Ubuntu ships it as `fdfind`.
as_user mkdir -p "$ACTUAL_HOME/.local/bin"
if command -v fdfind >/dev/null; then
  as_user ln -sf "$(command -v fdfind)" "$ACTUAL_HOME/.local/bin/fd"
fi

# UTF-8 locale (minimal WSL images often lack one)
if ! locale -a 2>/dev/null | grep -qi '^en_US\.utf-\?8$'; then
  locale-gen en_US.UTF-8 >/dev/null
  update-locale LANG=en_US.UTF-8
  info "Generated en_US.UTF-8 locale"
fi

apt-get -y autoremove

# ------------------------------ [3] dependencies -----------------------------
step "Installing dependencies..."

FAILED_DEPS=()

trim() {
  local s="$*"
  s="${s#"${s%%[![:space:]]*}"}"
  s="${s%"${s##*[![:space:]]}"}"
  printf '%s' "$s"
}

# True if $1 is on the real user's PATH (incl. ~/.local/bin and ~/.cargo/bin).
user_has() {
  as_user bash -c 'command -v "$1" >/dev/null 2>&1 || [ -x "$HOME/.cargo/bin/$1" ]' _ "$1"
}

# Install one table row. Returns non-zero on failure (never aborts the script).
# NB: called from an `if`, so `set -e` is off in here; failures are explicit.
install_dep() {
  local method name check cmd
  IFS='|' read -r method name check cmd <<<"$1"
  method="$(trim "$method")"
  name="$(trim "$name")"
  check="$(trim "$check")"
  cmd="$(trim "$cmd")"
  [[ -n "$check" ]] || check="${name%% *}"

  case "$method" in
  apt)
    if dpkg-query -W -f='${Status}' "$name" 2>/dev/null | grep -q 'install ok installed'; then
      info "[apt] $name - already installed"
      return 0
    fi
    info "[apt] $name"
    apt-get install -y --no-install-recommends "$name"
    ;;
  snap)
    command -v snap >/dev/null || {
      warn "snap not available (needs systemd in WSL)"
      return 1
    }
    if snap list "${name%% *}" >/dev/null 2>&1; then
      info "[snap] ${name%% *} - already installed"
      return 0
    fi
    info "[snap] $name"
    # shellcheck disable=SC2086  # NAME may carry flags (e.g. --classic)
    snap install $name
    ;;
  npm)
    command -v npm >/dev/null || {
      warn "npm not found - add an 'apt|npm' row above this one"
      return 1
    }
    if user_has "$check"; then
      info "[npm] $name - already installed"
      return 0
    fi
    info "[npm] $name"
    as_user npm install -g --prefix "$ACTUAL_HOME/.local" "$name"
    ;;
  pipx)
    command -v pipx >/dev/null || {
      warn "pipx not found - add an 'apt|pipx' row above this one"
      return 1
    }
    if user_has "$check"; then
      info "[pipx] $name - already installed"
      return 0
    fi
    info "[pipx] $name"
    as_user pipx install "$name"
    ;;
  cargo)
    if ! as_user bash -c 'export PATH="$HOME/.cargo/bin:$PATH"; command -v cargo' >/dev/null 2>&1; then
      warn "cargo not found - add an 'apt|cargo' row above this one"
      return 1
    fi
    if user_has "$check"; then
      info "[cargo] $name - already installed"
      return 0
    fi
    info "[cargo] $name"
    as_user bash -c 'export PATH="$HOME/.cargo/bin:$PATH"; cargo install "$1"' _ "$name"
    ;;
  cmd | rcmd)
    [[ -n "$cmd" ]] || {
      warn "[$method] $name has no COMMAND column"
      return 1
    }
    if user_has "$check" || command -v "$check" >/dev/null 2>&1; then
      info "[$method] $name - already installed"
      return 0
    fi
    info "[$method] $name"
    if [[ "$method" == "cmd" ]]; then
      as_user bash -c "set -o pipefail; $cmd"
    else
      bash -c "set -o pipefail; $cmd"
    fi
    ;;
  *)
    warn "Unknown METHOD '$method' in row: $1"
    return 1
    ;;
  esac
}

if [[ $SKIP_DEPS -eq 1 ]]; then
  info "Skipping dependencies (--skip-deps)"
elif [[ ${#DEPENDENCIES[@]} -eq 0 ]]; then
  info "DEPENDENCIES table is empty - nothing to install"
else
  for row in "${DEPENDENCIES[@]}"; do
    [[ -n "$(trim "$row")" ]] || continue
    if ! install_dep "$row"; then
      warn "Failed: $row"
      FAILED_DEPS+=("$row")
    fi
  done
  info "Processed ${#DEPENDENCIES[@]} row(s), ${#FAILED_DEPS[@]} failed"
fi

# ------------------------------ [4] Neovim -----------------------------------
step "Installing Neovim (apt)..."

# Migrate from the old manual install (tarball in /opt + symlink/PATH entry).
# /usr/local/bin comes before /usr/bin on PATH, so a leftover symlink would
# shadow the apt version.
if [[ -L /usr/local/bin/nvim ]] && [[ "$(readlink /usr/local/bin/nvim)" == /opt/nvim-linux-* ]]; then
  rm -f /usr/local/bin/nvim
  info "Removed old /usr/local/bin/nvim symlink"
fi
for old in /opt/nvim-linux-x86_64 /opt/nvim-linux-arm64; do
  if [[ -d "$old" ]]; then
    rm -rf "$old"
    info "Removed old manual install: $old"
  fi
done
if [[ -f "$ACTUAL_HOME/.bashrc" ]] && grep -q '/opt/nvim-linux-' "$ACTUAL_HOME/.bashrc"; then
  sed -i '\#/opt/nvim-linux-#d' "$ACTUAL_HOME/.bashrc"
  info "Removed stale Neovim PATH line from ~/.bashrc"
fi

apt-get install -y neovim
info "$(nvim --version | head -n1)"

# ------------------------------ [5] Oh My Posh -------------------------------
step "Installing Oh My Posh..."
curl -fsSL https://ohmyposh.dev/install.sh | bash -s -- -d /usr/local/bin

# The installer runs as root; make sure the user's cache stays writable.
mkdir -p "$ACTUAL_HOME/.cache/oh-my-posh"
chown -R "$ACTUAL_USER:$ACTUAL_GROUP" "$ACTUAL_HOME/.cache"

# ------------------------------ [6] chezmoi ----------------------------------
step "Installing chezmoi..."
CHEZMOI_BIN="$ACTUAL_HOME/.local/bin/chezmoi"
if [[ -x "$CHEZMOI_BIN" ]] || as_user bash -c 'command -v chezmoi' >/dev/null 2>&1; then
  info "chezmoi already installed"
  command -v chezmoi >/dev/null 2>&1 && CHEZMOI_BIN="$(command -v chezmoi)"
else
  as_user bash -c 'set -o pipefail; curl -fsSL get.chezmoi.io | sh -s -- -b "$HOME/.local/bin"'
fi

# ------------------------------ [7] dotfiles ---------------------------------
step "Applying dotfiles with chezmoi..."
if [[ ! -d "$ACTUAL_HOME/.local/share/chezmoi" ]]; then
  as_user "$CHEZMOI_BIN" init --apply "$DOTFILES_REPO"
else
  info "chezmoi already initialized, updating..."
  as_user "$CHEZMOI_BIN" update
fi

# ------------------------------ [8] TPM --------------------------------------
step "Installing Tmux Plugin Manager..."
TPM_DIR="$ACTUAL_HOME/.config/tpm/plugins/tpm"
as_user mkdir -p "$(dirname "$TPM_DIR")"
if [[ ! -d "$TPM_DIR" ]]; then
  as_user git clone --depth 1 https://github.com/tmux-plugins/tpm "$TPM_DIR"
else
  info "TPM already installed, updating..."
  as_user git -C "$TPM_DIR" pull --ff-only
fi

# ------------------------------ [9] conda ------------------------------------
step "Installing ${CONDA_FLAVOR}..."
if [[ $SKIP_CONDA -eq 1 ]]; then
  info "Skipping conda (--skip-conda)"
else
  case "$CONDA_FLAVOR" in
  miniconda)
    CONDA_DIR="/opt/miniconda3"
    CONDA_URL="https://repo.anaconda.com/miniconda/Miniconda3-latest-Linux-${CONDA_ARCH}.sh"
    ;;
  miniforge)
    CONDA_DIR="/opt/miniforge3"
    CONDA_URL="https://github.com/conda-forge/miniforge/releases/latest/download/Miniforge3-Linux-${CONDA_ARCH}.sh"
    ;;
  esac

  if [[ -x "$CONDA_DIR/bin/conda" ]]; then
    info "Already installed at $CONDA_DIR"
  else
    curl -fL --progress-bar -o "$WORKDIR/conda-installer.sh" "$CONDA_URL"
    bash "$WORKDIR/conda-installer.sh" -b -p "$CONDA_DIR"
    chown -R "$ACTUAL_USER:$ACTUAL_GROUP" "$CONDA_DIR"
    info "Installed to $CONDA_DIR"
  fi

  as_user "$CONDA_DIR/bin/conda" init bash
  # Keep new shells fast and clean; run `conda activate` when you need an env.
  as_user "$CONDA_DIR/bin/conda" config --set auto_activate_base false
fi

# ------------------------------ [10] plugins ----------------------------------
step "Pre-installing tmux and Neovim plugins..."
if [[ $SKIP_PLUGINS -eq 1 ]]; then
  info "Skipping plugins (--skip-plugins)"
else
  if [[ -x "$TPM_DIR/bin/install_plugins" ]] &&
    [[ -e "$ACTUAL_HOME/.tmux.conf" || -e "$ACTUAL_HOME/.config/tmux/tmux.conf" ]]; then
    as_user "$TPM_DIR/bin/install_plugins" || warn "TPM plugin install failed; press 'prefix + I' inside tmux."
  else
    info "No tmux config found; skipping TPM plugin install"
  fi

  if [[ -d "$ACTUAL_HOME/.config/nvim" ]]; then
    as_user timeout 300 nvim --headless "+Lazy! sync" +qa ||
      warn "Neovim plugin sync failed or timed out; run 'nvim' once to finish."
    echo
  else
    info "No ~/.config/nvim found; skipping lazy.nvim sync"
  fi
fi

# ------------------------------ [11] finalize --------------------------------
step "Finalizing setup..."
chown "$ACTUAL_USER:$ACTUAL_GROUP" "$LOG_FILE" 2>/dev/null || true

if [[ ${#FAILED_DEPS[@]} -gt 0 ]]; then
  warn "These DEPENDENCIES rows failed (see the log above):"
  for row in "${FAILED_DEPS[@]}"; do printf '      %s\n' "$row" >&2; done
fi

cat <<EOF

=== Installation Complete! ===

Start a new shell (or run: exec bash -l) to pick up any shell-config changes.

Verify:
  nvim --version | head -n1
  tmux -V
  oh-my-posh --version
  chezmoi --version
  conda --version        # if installed

Notes:
  - Fonts: Oh My Posh icons need a Nerd Font set in *Windows Terminal*, not in WSL.
  - Conda: the 'defaults' channels may require accepting Anaconda's Terms of
    Service ('conda tos accept' on recent versions). To avoid that, re-run with
    --conda-flavor miniforge (conda-forge only).
  - If tmux plugins didn't install: open tmux and press 'prefix + I'.
  - Full log: $LOG_FILE
EOF
