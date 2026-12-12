#!/usr/bin/env bash
# Opt-in, run by the same Linux account as agents-manager.
set -euo pipefail
umask 077
cd -- "$(dirname -- "$0")"
case "${1:-}" in
  up|down|check) ;;
  *) echo "Usage: $0 check|up|down" >&2; exit 2 ;;
esac
config="${AGENTS_FIRECRAWL_DIR:-$HOME/.config/chuk-agents/firecrawl}"
export AGENTS_FIRECRAWL_PORT="${AGENTS_FIRECRAWL_PORT:-13002}"
if [[ "$config" != /* || ! "$AGENTS_FIRECRAWL_PORT" =~ ^[1-9][0-9]{3,4}$ ]] ||
   ((AGENTS_FIRECRAWL_PORT < 1024 || AGENTS_FIRECRAWL_PORT > 65535)); then
  echo "Use an absolute directory and a port in 1024..65535." >&2
  exit 2
fi
compose=(docker compose --env-file /dev/null -f compose.yaml)
export FIRECRAWL_SECCOMP="$config/seccomp.json"
if [[ "$1" == down ]]; then
  FIRECRAWL_LOCAL_TOKEN=unused "${compose[@]}" down
  exit
fi
mkdir -p -- "$config"
[[ ! -L "$config" && -O "$config" && "$(stat -c '%a' "$config")" == 700 ]] ||
  { echo "Choose a private directory you own with mode 700." >&2; exit 1; }
checksum=cc3e61cabda6bbc1e53e54d27ba4d55a9d3be829b6dd1a596f4a7b31b1cc7849
if [[ ! -e "$FIRECRAWL_SECCOMP" ]]; then
  temp=$(mktemp "$config/profile.XXXXXX")
  trap 'rm -f -- "$temp"' EXIT
  curl -fsS --max-time 30 -o "$temp" \
    https://raw.githubusercontent.com/microsoft/playwright/v1.56.1/utils/docker/seccomp_profile.json
  printf '%s  %s\n' "$checksum" "$temp" | sha256sum --check --status
  mv -- "$temp" "$FIRECRAWL_SECCOMP"
fi
printf '%s  %s\n' "$checksum" "$FIRECRAWL_SECCOMP" | sha256sum --check --status ||
  { echo "Unexpected Playwright seccomp profile. Refusing to run." >&2; exit 1; }
if [[ ! -e "$config/token" ]]; then
  (set -o noclobber; openssl rand -hex 32 > "$config/token")
fi
[[ -f "$config/token" && ! -L "$config/token" && -O "$config/token" ]] || exit 1
chmod 600 "$config/token"
FIRECRAWL_LOCAL_TOKEN=$(<"$config/token")
[[ "$FIRECRAWL_LOCAL_TOKEN" =~ ^[[:xdigit:]]{64}$ ]] ||
  { echo "Invalid Firecrawl Local token." >&2; exit 1; }
export FIRECRAWL_LOCAL_TOKEN
case "$1" in
  check) "${compose[@]}" config --quiet ;;
  up)    "${compose[@]}" up --build --wait --wait-timeout 90 ;;
esac
