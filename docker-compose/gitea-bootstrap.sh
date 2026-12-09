#!/usr/bin/env bash
# One-shot bootstrap for the vm-svc services: zot -> gitea -> admin -> runner.
# Run on the Docker host from this directory: ./bootstrap.sh
set -euo pipefail
cd "$(dirname "$0")"

# shellcheck disable=SC1091
set -a; . ./gitea/.env; set +a

ADMIN_USER="${GITEA_ADMIN_USERNAME:-admin}"
ADMIN_EMAIL="${GITEA_ADMIN_EMAIL:-admin@example.com}"
ADMIN_PASS="${GITEA_ADMIN_PASSWORD:-admin123}"

if [[ -z "$ADMIN_PASS" ]]; then
  ADMIN_PASS="$(openssl rand -base64 24 | tr -dc 'A-Za-z0-9' | cut -c1-16)"
  echo "GITEA_ADMIN_PASSWORD=$ADMIN_PASS" >> gitea/.env
  echo "[i] generated Gitea admin password: $ADMIN_PASS (saved to gitea/.env)"
fi

wait_http() {
  local url=$1 name=$2
  for _ in $(seq 1 60); do
    if curl -sS -o /dev/null "$url" 2>/dev/null; then return 0; fi
    sleep 2
  done
  echo "[!] $name not ready: $url" >&2
  return 1
}

echo "[1/4] zot"
(cd zot-oci-registry && docker compose up -d)
wait_http "http://127.0.0.1:${ZOT_HTTP_PORT:-5000}/readyz" zot

echo "[2/4] gitea"
(cd gitea && docker compose up -d)
wait_http "http://127.0.0.1:${GITEA_HTTP_PORT:-3000}/" gitea

echo "[3/4] ensure admin"
out="$(cd gitea && docker compose exec -T -u git gitea gitea admin user create \
  --admin --username "$ADMIN_USER" --password "$ADMIN_PASS" \
  --email "$ADMIN_EMAIL" --must-change-password=false 2>&1)" || true
case "$out" in
  *"already exists"*) echo "[i] admin '$ADMIN_USER' already exists, skip" ;;
  *) echo "$out" | tail -2 ;;
esac

echo "[4/4] register runner"
TOKEN="$(cd gitea && docker compose exec -T -u git gitea gitea actions generate-runner-token | tr -d '\r' | tail -1)"
if [[ -z "$TOKEN" ]]; then
  echo "[!] failed to generate runner registration token" >&2
  exit 1
fi
sed -i "s|^GITEA_RUNNER_REGISTRATION_TOKEN=.*|GITEA_RUNNER_REGISTRATION_TOKEN=$TOKEN|" gitea-runner/.env
(cd gitea-runner && docker compose up -d)

echo "[done] gitea http://127.0.0.1:${GITEA_HTTP_PORT:-3000}  zot http://127.0.0.1:${ZOT_HTTP_PORT:-5000}"
echo "[done] admin user: $ADMIN_USER"
