#!/usr/bin/env bash
# Runs ON THE VPS. Swaps the running image, waits for the app to come up, and
# rolls back to the previous image if it doesn't. Shipped by the deploy
# workflow on every run, so this file in git is the source of truth.
#
#   usage: ./deploy.sh ghcr.io/owner/repo:sha-1a2b3c4
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$APP_DIR"

NEW_IMAGE="${1:?usage: deploy.sh <image-ref>}"
[ -f .env ] || { echo "missing $APP_DIR/.env — see docs/deployment.md" >&2; exit 1; }
[ -f .env.app ] || { echo "missing $APP_DIR/.env.app — see docs/deployment.md" >&2; exit 1; }

read_env() { grep -E "^$1=" .env | tail -n1 | cut -d= -f2- || true; }

write_env() { # write_env KEY VALUE
  if grep -qE "^$1=" .env; then
    sed -i "s|^$1=.*|$1=$2|" .env
  else
    printf '%s=%s\n' "$1" "$2" >> .env
  fi
}

PORT="$(read_env APP_PORT)"; PORT="${PORT:-3000}"
PREV_IMAGE="$(read_env IMAGE)"

# Liveness: the container process serves requests at all.
wait_alive() {
  for _ in $(seq 1 45); do
    curl -fsS -m 3 "http://127.0.0.1:${PORT}/api/health" >/dev/null 2>&1 && return 0
    sleep 2
  done
  return 1
}

# Smoke: a real page that reads Supabase actually renders.
smoke() {
  for _ in $(seq 1 5); do
    curl -fsS -m 10 -o /dev/null "http://127.0.0.1:${PORT}/pl/menu" && return 0
    sleep 3
  done
  return 1
}

bring_up() {
  write_env IMAGE "$1"
  docker compose pull web
  docker compose up -d --remove-orphans web
}

echo "==> deploying $NEW_IMAGE (previous: ${PREV_IMAGE:-none})"
bring_up "$NEW_IMAGE"

FAILURE=""
if ! wait_alive; then
  FAILURE="container never became healthy"
elif ! smoke; then
  # Either the release is broken or Supabase is unreachable. Rolling back is
  # still right: it restores a version known to have worked, and the non-zero
  # exit surfaces the incident either way.
  FAILURE="/pl/menu did not return 200"
fi

if [ -z "$FAILURE" ]; then
  echo "==> deploy ok: $NEW_IMAGE"
  docker image prune -f --filter 'until=336h' >/dev/null 2>&1 || true
  exit 0
fi

echo "!!! deploy failed: $FAILURE" >&2
docker compose logs --tail 80 web >&2 || true

if [ -z "$PREV_IMAGE" ] || [ "$PREV_IMAGE" = "$NEW_IMAGE" ]; then
  echo "!!! no previous image to roll back to — service is DOWN" >&2
  exit 1
fi

echo "==> rolling back to $PREV_IMAGE" >&2
bring_up "$PREV_IMAGE"
if wait_alive; then
  echo "==> rollback to $PREV_IMAGE is live" >&2
else
  echo "!!! ROLLBACK ALSO UNHEALTHY — service is DOWN" >&2
fi
exit 1
