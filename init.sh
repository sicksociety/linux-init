#!/bin/bash
set -e  # Exit on error

echo "=== WSL Configuration Recovery Script ==="
echo "Starting installation..."

# Update system
echo "[1/9] Updating system packages..."
sudo apt update && sudo apt upgrade -y
sudo apt install -y unzip tmux git curl wget build-essential

# Install Neovim
echo "[2/9] Installing Neovim..."
curl -LO https://github.com/neovim/neovim/releases/latest/download/nvim-linux-x86_64.tar.gz
sudo rm -rf /opt/nvim-linux-x86_64
sudo tar -C /opt -xzf nvim-linux-x86_64.tar.gz
rm nvim-linux-x86_64.tar.gz

# Add Neovim to PATH if not already present
if ! grep -q "/opt/nvim-linux-x86_64/bin" ~/.bashrc; then
    echo 'export PATH="$PATH:/opt/nvim-linux-x86_64/bin"' >> ~/.bashrc
fi

# Install Oh My Posh
echo "[3/8] Installing Oh My Posh..."
curl -s https://ohmyposh.dev/install.sh | sudo bash -s -- -d /bin

# Install Chezmoi
echo "[4/8] Installing Chezmoi..."
if ! command -v chezmoi &> /dev/null; then
    sh -c "$(curl -fsLS get.chezmoi.io)" -- -b $HOME/.local/bin
    export PATH="$HOME/.local/bin:$PATH"
    if ! grep -q "$HOME/.local/bin" ~/.bashrc; then
        echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc
    fi
else
    echo "Chezmoi already installed"
fi

# Apply dotfiles with Chezmoi
echo "[5/8] Applying dotfiles with Chezmoi..."
if [ ! -d "$HOME/.local/share/chezmoi" ]; then
    $HOME/.local/bin/chezmoi init --apply https://github.com/sicksociety/dotfiles.git
else
    echo "Chezmoi already initialized, updating..."
    $HOME/.local/bin/chezmoi update
fi

# Install TPM (Tmux Plugin Manager)
echo "[6/8] Installing Tmux Plugin Manager..."
if [ ! -d "$HOME/.tmux/plugins/tpm" ]; then
    git clone https://github.com/tmux-plugins/tpm ~/.tmux/plugins/tpm
else
    echo "TPM already installed, updating..."
    cd ~/.tmux/plugins/tpm && git pull
fi

# Download Miniconda installer
echo "[7/8] Downloading Miniconda..."
if [ ! -f "$HOME/Miniconda3-latest-Linux-x86_64.sh" ]; then
    wget -P ~ https://repo.anaconda.com/miniconda/Miniconda3-latest-Linux-x86_64.sh

echo ""fi
ll Miniconda if not already installed
echo "[8/8] Installing Miniconda..."
if [ ! -d "$HOME/miniconda3" ]; then
    bash ~/Miniconda3-latest-Linux-x86_64.sh -b -p ~/miniconda3
    ~/miniconda3/bin/conda init bash
else
    echo "Miniconda already installed"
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

