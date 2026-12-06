#!/usr/bin/env bash
# uninstall.sh -- 卸载 telemetrygen
set -euo pipefail
cd "$(dirname "$0")"

kubectl delete -f manifests.yaml --ignore-not-found

echo ""
echo "[OK] telemetrygen 已卸载"
