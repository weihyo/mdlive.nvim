#!/usr/bin/env bash
# Keep the rolling channel separate from the minimum version in mise.lock.
set -euo pipefail
case "$(uname -s)-$(uname -m)" in
  Linux-x86_64) asset=nvim-linux-x86_64 ;;
  Darwin-arm64) asset=nvim-macos-arm64 ;;
  *) echo "Unsupported Neovim stable runner" >&2; exit 1 ;;
esac

# A moving tag needs the digest of the current release asset.
digest=$(curl -fsSL --retry 3 https://api.github.com/repos/neovim/neovim/releases/tags/stable |
  jq -er --arg name "$asset.tar.gz" '.assets[] | select(.name == $name) | .digest')
[[ "$digest" =~ ^sha256:[a-f0-9]{64}$ ]]
cd "${RUNNER_TEMP:?}"
curl -fsSL --retry 3 "https://github.com/neovim/neovim/releases/download/stable/$asset.tar.gz" -o "$asset.tar.gz"
printf '%s  %s\n' "${digest#sha256:}" "$asset.tar.gz" | shasum -a 256 -c -
tar -xzf "$asset.tar.gz"
echo "NVIM=$PWD/$asset/bin/nvim" >> "${GITHUB_ENV:?}"
