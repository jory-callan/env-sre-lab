#!/bin/bash
# install.sh — 测试链路 E：Vector → VLSingle（HTTP jsonline）
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NS="test-vlogs-vector"

kubectl apply -f "$SCRIPT_DIR/manifests.yaml"

echo ">> 等待 VLSingle 就绪..."
kubectl -n "$NS" rollout status deploy/vlsingle-test-vlsingle --timeout=180s

echo ">> 等待 Vector DaemonSet 就绪..."
kubectl -n "$NS" rollout status ds/test-vector --timeout=180s

echo ""
echo "✅ 链路 E 就绪"
echo "   Web UI: https://test-vlogs-vector.demo.internal/select/vmui/"
echo "   查询示例: curl -k --resolve test-vlogs-vector.demo.internal:443:192.168.5.250 \\"
echo "             'https://test-vlogs-vector.demo.internal/select/logsql/query?query=*&limit=5'"
