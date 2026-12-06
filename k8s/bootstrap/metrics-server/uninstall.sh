#!/usr/bin/env bash
# uninstall.sh -- 卸载独立 metrics-server
set -euo pipefail

helm uninstall metrics-server -n kube-system --ignore-not-found

echo "[OK] metrics-server 已卸载"
echo "     内置版仍处于禁用状态，卸载后 kubectl top 将不可用"
