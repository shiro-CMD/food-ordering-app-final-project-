#!/usr/bin/env bash
# Shared helpers for all scripts (sourced, not run directly).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
NS=food-ordering
SERVICES=(gateway registration login menu order frontend)

# Load .env SAFELY. We must NOT use "source .env": an Atlas URI contains "&" (retryWrites=true&w=majority)
# and the shell would treat "&" as "run in background", silently cutting the value. This reads KEY=VALUE literally.
load_env() {
  if [ -f "$ROOT/.env" ]; then
    local line key val
    while IFS= read -r line || [ -n "$line" ]; do
      line="${line%$'\r'}"                                   # tolerate Windows line endings
      case "$line" in ''|\#*) continue;; esac                 # skip blank lines and comments
      case "$line" in *=*) ;; *) continue;; esac
      key="${line%%=*}"; val="${line#*=}"
      key="${key//[[:space:]]/}"
      case "$val" in \"*\") val="${val#\"}"; val="${val%\"}";; \'*\') val="${val#\'}"; val="${val%\'}";; esac   # optional surrounding quotes
      [[ "$key" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] && export "$key=$val"
    done < "$ROOT/.env"
  fi
  DOMAIN="${DOMAIN:-aupp.com}"
}
need() { command -v "$1" >/dev/null 2>&1 || { echo "ERROR: '$1' is not installed or not in PATH." >&2; exit 1; }; }
info() { printf '\033[1;34m==> %s\033[0m\n' "$*"; }
ok()   { printf '\033[1;32m OK  %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33mWARN %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31mERR  %s\033[0m\n' "$*" >&2; exit 1; }
