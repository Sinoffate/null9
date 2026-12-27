#!/usr/bin/env bash
# Installs what it takes to build the share part on an Ubuntu build machine.
set -euo pipefail

# The WebRTC library in it needs this version or newer, and Ubuntu's own is older.
version=21
# LLVM's own key for its packages, as https://apt.llvm.org names it.
fingerprint=6084F3CF814B57C1CF12EFD515CF4D18AF4F7421

key=$(mktemp)
trap 'rm -f "$key"' EXIT
curl -fsSL --retry 8 --retry-all-errors -o "$key" https://apt.llvm.org/llvm-snapshot.gpg.key
# The fingerprint of each main key. It signs its own subkeys.
found=$(gpg --show-keys --with-colons "$key" |
  awk -F: '$1 == "pub" { main = 1 } $1 == "fpr" && main { print $10; main = 0 }')
if [ "$found" != "$fingerprint" ]; then
  echo "::error::LLVM's key has changed to $found"
  exit 1
fi
sudo install -m 644 "$key" /etc/apt/trusted.gpg.d/llvm.asc
. /etc/os-release
echo "deb https://apt.llvm.org/$VERSION_CODENAME/ llvm-toolchain-$VERSION_CODENAME-$version main" |
  sudo tee /etc/apt/sources.list.d/llvm.list
sudo apt-get update
sudo apt-get install -y "clang-$version" pkg-config libglib2.0-dev \
  libpulse-dev libxcb1-dev
