#!/bin/bash
set -e

echo "=== Forensics Tools Installation Script ==="
echo "This will install Volatility 2, Volatility 3, and Chainsaw"
echo ""

# Check if conda is available
if ! command -v conda &> /dev/null; then
    echo "Error: Conda is not installed or not in PATH"
    echo "Please run init.sh first or install Miniconda manually"
    echo "Expected location: /opt/miniconda3"
    exit 1
fi

# Initialize conda for bash if not already done
eval "$(/opt/miniconda3/bin/conda shell.bash hook)" 2>/dev/null || true

# Accept conda Terms of Service
echo "Accepting conda Terms of Service..."
conda config --set channel_priority flexible 2>/dev/null || true
conda tos accept --override-channels --channel https://repo.anaconda.com/pkgs/main 2>/dev/null || true
conda tos accept --override-channels --channel https://repo.anaconda.com/pkgs/r 2>/dev/null || true

# Create tools directory
echo "[1/6] Creating /tools directory..."
sudo mkdir -p /tools
sudo chown $USER:$USER /tools
cd /tools

# Install Volatility 3 (Python 3)
echo "[2/6] Installing Volatility 3..."
if [ ! -d "/tools/volatility3" ]; then
    git clone https://github.com/volatilityfoundation/volatility3.git
    cd volatility3
    
    # Create conda environment for vol3
    echo "Creating conda environment for Volatility 3..."
    conda create -n vol3 python=3.11 -y
    
    # Activate and install dependencies
    eval "$(/opt/miniconda3/bin/conda shell.bash hook)"
    conda activate vol3
    
    # Install volatility3 with all dependencies
    pip install -e ".[full]"
    
    conda deactivate
    
    cd /tools
else
    echo "Volatility 3 already installed"
fi

# Install Volatility 2 (Python 2.7)
echo "[3/6] Installing Volatility 2..."
if [ ! -d "/tools/volatility2" ]; then
    git clone https://github.com/volatilityfoundation/volatility.git volatility2
    cd volatility2
    
    # Create conda environment for vol2
    echo "Creating conda environment for Volatility 2..."
    conda create -n vol2 python=2.7 -y
    
    # Activate and install dependencies
    eval "$(/opt/miniconda3/bin/conda shell.bash hook)"
    conda activate vol2
    
    # Install dependencies for vol2 (only the essential ones that work with Python 2.7)
    pip install pycrypto distorm3 || true
    # Try to install optional dependencies, but don't fail if they don't work
    pip install Pillow==6.2.2 2>/dev/null || echo "Pillow not installed (optional)"
    pip install openpyxl==2.6.4 2>/dev/null || echo "openpyxl not installed (optional)"
    pip install ujson==1.35 2>/dev/null || echo "ujson not installed (optional)"
    
    conda deactivate
    
    cd /tools
else
    echo "Volatility 2 already installed"
fi

# Install Chainsaw
echo "[4/6] Installing Chainsaw..."
if [ ! -f "/tools/chainsaw/chainsaw" ]; then
    mkdir -p /tools/chainsaw
    cd /tools
    
    # Detect architecture
    ARCH=$(uname -m)
    if [ "$ARCH" = "x86_64" ]; then
        CHAINSAW_URL="https://github.com/WithSecureLabs/chainsaw/releases/latest/download/chainsaw_x86_64-unknown-linux-gnu.tar.gz"
    elif [ "$ARCH" = "aarch64" ]; then
        CHAINSAW_URL="https://github.com/WithSecureLabs/chainsaw/releases/latest/download/chainsaw_aarch64-unknown-linux-gnu.tar.gz"
    else
        echo "Unsupported architecture: $ARCH"
        exit 1
    fi
    
    echo "Downloading Chainsaw for $ARCH..."
    wget -q --show-progress "$CHAINSAW_URL" -O chainsaw.tar.gz
    
    # Extract with strip-components to remove the top-level directory
    tar -xzf chainsaw.tar.gz -C chainsaw --strip-components=1
    
    rm chainsaw.tar.gz
    chmod +x /tools/chainsaw/chainsaw
    
    cd /tools
else
    echo "Chainsaw already installed"
fi

# Create aliases
echo "[5/6] Creating aliases..."

# Add forensics aliases to .bashrc
if ! grep -q "# Forensics Tools Aliases" ~/.bashrc; then
    cat >> ~/.bashrc << 'EOF'

# Forensics Tools Aliases
alias vol3='eval "$(/opt/miniconda3/bin/conda shell.bash hook)" && conda activate vol3 && vol'
alias vol2='eval "$(/opt/miniconda3/bin/conda shell.bash hook)" && conda activate vol2 && python /tools/volatility2/vol.py'
alias chainsaw='/tools/chainsaw/chainsaw'

# Helper to deactivate conda after vol usage
alias vol-exit='conda deactivate'
EOF
    echo "Aliases added to ~/.bashrc"
else
    echo "Aliases already exist in ~/.bashrc"
fi

# Create wrapper scripts for better usability
echo "[6/6] Creating wrapper scripts..."

# Vol3 wrapper
cat > /tools/vol3.sh << 'EOF'
#!/bin/bash
eval "$(/opt/miniconda3/bin/conda shell.bash hook)"
conda activate vol3
vol "$@"
EXITCODE=$?
conda deactivate
exit $EXITCODE
EOF
chmod +x /tools/vol3.sh

# Vol2 wrapper
cat > /tools/vol2.sh << 'EOF'
#!/bin/bash
eval "$(/opt/miniconda3/bin/conda shell.bash hook)"
conda activate vol2
python /tools/volatility2/vol.py "$@"
EXITCODE=$?
conda deactivate
exit $EXITCODE
EOF
chmod +x /tools/vol2.sh

# Create symlinks in /usr/local/bin (optional, aliases are primary method)
if [ -w /usr/local/bin ]; then
    sudo ln -sf /tools/vol3.sh /usr/local/bin/vol3-script 2>/dev/null || true
    sudo ln -sf /tools/vol2.sh /usr/local/bin/vol2-script 2>/dev/null || true
    sudo ln -sf /tools/chainsaw/chainsaw /usr/local/bin/chainsaw 2>/dev/null || true
fi

echo ""
echo "=== Installation Complete! ==="
echo ""
echo "Installed tools:"
echo "  - Volatility 3: /tools/volatility3 (Python 3.11 in 'vol3' conda env)"
echo "  - Volatility 2: /tools/volatility2 (Python 2.7 in 'vol2' conda env)"
echo "  - Chainsaw: /tools/chainsaw"
echo ""
echo "Usage:"
echo "  vol3 -h              # Run Volatility 3"
echo "  vol2 -h              # Run Volatility 2"
echo "  chainsaw --help      # Run Chainsaw"
echo ""
echo "The tools are available as commands from anywhere!"
echo ""
echo "To apply aliases in current session:"
echo "  source ~/.bashrc"
echo ""

# Ask if user wants to install PDF analysis tools
echo "=== PDF Analysis Tools Installation ==="
echo ""
read -p "Do you want to install Didier Stevens PDF analysis tools? (y/n) " -n 1 -r
echo ""
if [[ $REPLY =~ ^[Yy]$ ]]; then
    echo ""
    echo "[7/7] Installing PDF Analysis Tools..."
    
    # Clone Didier Stevens Suite
    if [ ! -d "/tools/DidierStevensSuite" ]; then
        cd /tools
        git clone https://github.com/DidierStevens/DidierStevensSuite.git
        cd DidierStevensSuite
        chmod +x *.py
    else
        echo "DidierStevensSuite already exists, updating..."
        cd /tools/DidierStevensSuite
        git pull
    fi
    
    # Add PDF tools aliases to .bashrc if not already present
    if ! grep -q "# Didier Stevens PDF Tools" ~/.bashrc; then
        cat >> ~/.bashrc << 'EOF'

# Didier Stevens PDF Tools
alias pdf-parser='python3 /tools/DidierStevensSuite/pdf-parser.py'
alias pdfid='python3 /tools/DidierStevensSuite/pdfid.py'
alias make-pdf-javascript='python3 /tools/DidierStevensSuite/make-pdf-javascript.py'
alias make-pdf-embedded='python3 /tools/DidierStevensSuite/make-pdf-embedded.py'
alias pdftool='python3 /tools/DidierStevensSuite/pdftool.py'

# Other useful Didier Stevens tools
alias base64dump='python3 /tools/DidierStevensSuite/base64dump.py'
alias zipdump='python3 /tools/DidierStevensSuite/zipdump.py'
alias oledump='python3 /tools/DidierStevensSuite/oledump.py'
alias rtfdump='python3 /tools/DidierStevensSuite/rtfdump.py'
alias xmldump='python3 /tools/DidierStevensSuite/xmldump.py'
alias emldump='python3 /tools/DidierStevensSuite/emldump.py'
alias msodde='python3 /tools/DidierStevensSuite/msodde.py'
alias numbers-to-string='python3 /tools/DidierStevensSuite/numbers-to-string.py'
alias xor-kpa='python3 /tools/DidierStevensSuite/xor-kpa.py'
alias translate='python3 /tools/DidierStevensSuite/translate.py'
EOF
        echo "✓ PDF tools aliases added to ~/.bashrc"
    else
        echo "✓ PDF tools aliases already exist in ~/.bashrc"
    fi
    
    echo ""
    echo "=== PDF Tools Installed! ==="
    echo ""
    echo "Main PDF Analysis Tools:"
    echo "  pdf-parser        - Parse PDF documents"
    echo "  pdfid             - Quick PDF triage"
    echo "  oledump           - MS Office analysis"
    echo "  zipdump           - ZIP/DOCX analysis"
    echo "  rtfdump           - RTF analysis"
    echo "  emldump           - Email analysis"
    echo ""
    echo "See PDF-TOOLS.md for complete documentation"
    echo ""
else
    echo "Skipping PDF tools installation"
    echo "You can install them later by running: ./install-pdf-tools.sh"
    echo ""
fi
