#!/bin/bash
# install.sh — 测试链路 A：VLAgent → VLSingle
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NS="test-vlogs-vlagent"

kubectl apply -f "$SCRIPT_DIR/manifests.yaml"

echo ">> 等待 VLSingle 就绪..."
kubectl -n "$NS" rollout status deploy/vlsingle-test-vlsingle --timeout=180s

echo ">> 等待 VLAgent DaemonSet 就绪..."
kubectl -n "$NS" rollout status ds/vlagent-test-vlagent --timeout=180s

echo ""
echo "✅ 链路 A 就绪"
echo "   Web UI: https://test-vlogs-agent.demo.internal/select/vmui/"
echo "   查询示例: curl -k --resolve test-vlogs-agent.demo.internal:443:192.168.5.250 \\"
echo "             'https://test-vlogs-agent.demo.internal/select/logsql/query?query=*&limit=5'"
