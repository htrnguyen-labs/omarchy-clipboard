#!/usr/bin/env bash
set -euo pipefail

project_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
plugin_id=nguyenn.clipboard
target="$HOME/.config/omarchy/plugins/$plugin_id"

command -v rsync >/dev/null || { echo "rsync is required" >&2; exit 1; }
command -v omarchy-restart-shell >/dev/null || { echo "omarchy-restart-shell is required" >&2; exit 1; }
jq -e --arg id "$plugin_id" '.id == $id' "$project_dir/manifest.json" >/dev/null || {
  echo "Unexpected plugin manifest in $project_dir" >&2
  exit 1
}

mkdir -p -- "$target"
rsync -a \
  --exclude='/.git/' \
  --exclude='/.agents/' \
  --exclude='/.claude/' \
  --exclude='/.ruff_cache/' \
  --exclude='/skills-lock.json' \
  "$project_dir/" "$target/"
omarchy-restart-shell
