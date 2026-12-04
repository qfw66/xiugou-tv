#!/bin/bash
set -euo pipefail

# Usage: bash build_macos.sh [output-directory] [arm64|x86_64|universal]
if [[ "$(uname -s)" != Darwin ]]; then
  echo 'The live-service supervisor must be built with the macOS SDK.' >&2
  exit 1
fi
source_dir="$(cd "$(dirname "$0")" && pwd)"
output_dir="${1:-$source_dir/../../dist/live-service}"
architecture="${2:-$(uname -m)}"
case "$architecture" in
  arm64|x86_64) arch_flags=(-arch "$architecture") ;;
  universal) arch_flags=(-arch arm64 -arch x86_64) ;;
  *) echo "Unsupported architecture: $architecture" >&2; exit 1 ;;
esac
mkdir -p "$output_dir"
xcrun --sdk macosx clang -std=c11 -O2 -Wall -Wextra -Werror \
  -mmacosx-version-min=11.0 "${arch_flags[@]}" \
  "$source_dir/live_service_macos.c" -o "$output_dir/xiugou-live-service"
chmod 755 "$output_dir/xiugou-live-service"
