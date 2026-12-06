#!/bin/bash
# install.sh — 测试链路 B：Fluent Bit → VLSingle（直写 OTLP）
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NS="test-vlogs-fluentbit"

kubectl apply -f "$SCRIPT_DIR/manifests.yaml"

echo ">> 等待 VLSingle 就绪..."
kubectl -n "$NS" rollout status deploy/vlsingle-test-vlsingle --timeout=180s

echo ">> 等待 Fluent Bit DaemonSet 就绪..."
kubectl -n "$NS" rollout status ds/test-fluent-bit --timeout=180s

echo ""
echo "✅ 链路 B 就绪"
echo "   Web UI: https://test-vlogs-fluentbit.demo.internal/select/vmui/"
echo "   查询示例: curl -k --resolve test-vlogs-fluentbit.demo.internal:443:192.168.5.250 \\"
echo "             'https://test-vlogs-fluentbit.demo.internal/select/logsql/query?query=*&limit=5'"
