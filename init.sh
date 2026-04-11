#!/bin/bash
set -e  # Exit on error

# Check if running with sudo
if [ "$EUID" -ne 0 ]; then 
    echo "This script requires sudo privileges. Restarting with sudo..."
    exec sudo -E bash "$0" "$@"
fi

# Get the actual user (not root when using sudo)
ACTUAL_USER=${SUDO_USER:-$USER}
ACTUAL_HOME=$(eval echo ~$ACTUAL_USER)

echo "=== WSL Configuration Recovery Script ==="
echo "Running as: root (for user: $ACTUAL_USER)"
echo "Starting installation..."

# Update system
echo "[1/9] Updating system packages..."
apt update && apt upgrade -y
apt install -y unzip tmux git curl wget build-essential

# Install Neovim
echo "[2/9] Installing Neovim..."
cd /tmp
rm -f nvim-linux-x86_64.tar.gz
curl -LO https://github.com/neovim/neovim/releases/latest/download/nvim-linux-x86_64.tar.gz
rm -rf /opt/nvim-linux-x86_64
tar -C /opt -xzf nvim-linux-x86_64.tar.gz
rm nvim-linux-x86_64.tar.gz
cd -

# Add Neovim to PATH if not already present
if ! grep -q "/opt/nvim-linux-x86_64/bin" $ACTUAL_HOME/.bashrc; then
    echo 'export PATH="$PATH:/opt/nvim-linux-x86_64/bin"' >> $ACTUAL_HOME/.bashrc
    chown $ACTUAL_USER:$ACTUAL_USER $ACTUAL_HOME/.bashrc
fi

# Install Oh My Posh
echo "[3/9] Installing Oh My Posh..."
curl -s https://ohmyposh.dev/install.sh | bash -s -- -d /bin

# Fix oh-my-posh cache permissions
mkdir -p $ACTUAL_HOME/.cache/oh-my-posh
chown -R $ACTUAL_USER:$ACTUAL_USER $ACTUAL_HOME/.cache

# Install Chezmoi
echo "[4/9] Installing Chezmoi..."
if ! command -v chezmoi &> /dev/null; then
    sudo -u $ACTUAL_USER sh -c "$(curl -fsLS get.chezmoi.io)" -- -b $ACTUAL_HOME/.local/bin
    if ! grep -q "$ACTUAL_HOME/.local/bin" $ACTUAL_HOME/.bashrc; then
        echo 'export PATH="$HOME/.local/bin:$PATH"' >> $ACTUAL_HOME/.bashrc
        chown $ACTUAL_USER:$ACTUAL_USER $ACTUAL_HOME/.bashrc
    fi
else
    echo "Chezmoi already installed"
fi

# Apply dotfiles with Chezmoi
echo "[5/9] Applying dotfiles with Chezmoi..."
if [ ! -d "$ACTUAL_HOME/.local/share/chezmoi" ]; then
    sudo -u $ACTUAL_USER $ACTUAL_HOME/.local/bin/chezmoi init --apply https://github.com/sicksociety/dotfiles.git
else
    echo "Chezmoi already initialized, updating..."
    sudo -u $ACTUAL_USER $ACTUAL_HOME/.local/bin/chezmoi update
fi

# Install TPM (Tmux Plugin Manager)
echo "[6/9] Installing Tmux Plugin Manager..."
if [ ! -d "$ACTUAL_HOME/.tmux/plugins/tpm" ]; then
    sudo -u $ACTUAL_USER git clone https://github.com/tmux-plugins/tpm $ACTUAL_HOME/.tmux/plugins/tpm
else
    echo "TPM already installed, updating..."
    cd $ACTUAL_HOME/.tmux/plugins/tpm && sudo -u $ACTUAL_USER git pull
    cd -
fi

# Download Miniconda installer
echo "[7/9] Downloading Miniconda..."
if [ ! -f "/tmp/Miniconda3-latest-Linux-x86_64.sh" ]; then
    wget -P /tmp https://repo.anaconda.com/miniconda/Miniconda3-latest-Linux-x86_64.sh
fi

# Install Miniconda if not already installed
echo "[8/9] Installing Miniconda..."
if [ ! -d "/opt/miniconda3" ]; then
    bash /tmp/Miniconda3-latest-Linux-x86_64.sh -b -p /opt/miniconda3
    chown -R $ACTUAL_USER:$ACTUAL_USER /opt/miniconda3
    sudo -u $ACTUAL_USER /opt/miniconda3/bin/conda init bash
    # Clean up installer
    rm -f /tmp/Miniconda3-latest-Linux-x86_64.sh
    echo "Miniconda installed to /opt/miniconda3 and installer cleaned up"
else
    echo "Miniconda already installed at /opt/miniconda3"
    # Clean up installer if it exists
    rm -f /tmp/Miniconda3-latest-Linux-x86_64.sh
fi

# Finalize
echo "[9/9] Finalizing setup..."

echo ""
echo "=== Installation Complete! ==="
echo ""
echo "IMPORTANT: Run this command to apply PATH changes:"
echo "  source ~/.bashrc"
echo ""
echo "Or simply start a new shell session."
echo ""
echo "After sourcing, verify installations:"
echo "  nvim --version"
echo "  tmux -V"
echo "  oh-my-posh --version"
echo "  chezmoi --version"
echo ""
echo "Next steps:"
echo "  - Open tmux and press 'prefix + I' to install tmux plugins"
echo "  - Run 'nvim' to let lazy.nvim install plugins"
echo ""

