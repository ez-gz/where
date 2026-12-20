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
  "$bridge" install where -- "$bin_dir/where-mcp"
  echo "Register 'where' on ZOS, fill the private config, then follow the printed bootstrap command."
fi
