#!/usr/bin/env bash
set -euo pipefail

if [[ $# -gt 1 || ( $# -eq 1 && "$1" != --zos ) ]]; then
  echo "Usage: $0 [--zos]" >&2
  exit 2
fi
if [[ "$(uname -s)" != Darwin ]]; then
  echo "where-mcp requires macOS Shortcuts." >&2
  exit 1
fi
if ! command -v uv >/dev/null; then
  echo "Install uv first: https://docs.astral.sh/uv/getting-started/installation/" >&2
  exit 1
fi

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
bin_dir="$(uv tool dir --bin)"
uv tool install --python 3.12 --reinstall "$root/mcp"
echo "MCP stdio command: $bin_dir/where-mcp"

if [[ "${1:-}" == --zos ]]; then
  if [[ ! -x "$bin_dir/zos-device" ]] && ! command -v zos-device >/dev/null; then
    uv tool install --python 3.12 \
      'zos-device @ git+https://github.com/ez-gz/zos.git@v3.4.0#subdirectory=device'
  fi
  bridge="$bin_dir/zos-device"
  if [[ ! -x "$bridge" ]]; then
    bridge="$(command -v zos-device)"
  fi
  echo "Do not run the bootstrap command below until ZOS policy is in place."
  "$bridge" install where -- "$bin_dir/where-mcp"
  echo "1. Register 'where' on ZOS and fill the private config."
  echo "2. In ZOS policy, deny where_* for all clients. Add exceptions only for the intended"
  echo "   ChatGPT client, keep write approvals, and remove any grants for other clients."
  echo "3. Only then run the printed bootstrap command."
fi
