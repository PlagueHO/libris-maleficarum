#!/bin/bash
set -e

echo "🚀 Starting devcontainer post-create setup..."

# Install Azure Developer CLI (azd)
echo "📦 Installing Azure Developer CLI (azd)..."
if ! command -v azd &> /dev/null; then
    curl -fsSL https://aka.ms/install-azd.sh | bash
    echo "✅ Azure Developer CLI (azd) installed successfully"
else
    echo "✅ Azure Developer CLI (azd) already installed"
fi

# Install the repository-pinned Aspire CLI.
echo "📦 Installing Aspire CLI..."
aspire_version=$(node -p "JSON.parse(require('node:fs').readFileSync('dotnet-tools.json', 'utf8')).tools['aspire.cli'].version")
dotnet tool update --global Aspire.Cli --version "$aspire_version" --allow-downgrade
echo "✅ Aspire CLI installed successfully"

# Install ReportGenerator (global dotnet tool)
echo "📦 Installing ReportGenerator CLI..."
if ! dotnet tool list -g | grep -q "dotnet-reportgenerator-globaltool"; then
    dotnet tool install -g dotnet-reportgenerator-globaltool
    echo "✅ ReportGenerator CLI installed successfully"
else
    echo "✅ ReportGenerator CLI already installed"
fi

# Install frontend dependencies
echo "📦 Installing frontend dependencies (pnpm)..."
if [ -d "libris-maleficarum-app" ]; then
    cd libris-maleficarum-app
    pnpm install
    echo "✅ Frontend dependencies installed successfully"
    cd ..
else
    echo "⚠️  Frontend app directory not found, skipping pnpm install"
fi

echo "✨ Devcontainer setup complete!"
