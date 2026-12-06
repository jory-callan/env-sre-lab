#!/bin/bash
# download-plugins.sh — 预下载 Grafana 插件到本地目录
# 用法: bash download-plugins.sh [目标目录]
# 默认下载到脚本所在目录的 plugins/ 下
set -euo pipefail

DEST="${1:-$(cd "$(dirname "$0")" && pwd)/plugins}"

# GitHub 加速前缀，置空则直连 GitHub，例如: GH_PROXY= bash download-plugins.sh
GH_PROXY="${GH_PROXY:-https://gh-proxy.com/}"
VM_METRICS_VERSION="${VM_METRICS_VERSION:-v1.0.1}" # or final v0.26.1
VM_LOGS_VERSION="${VM_LOGS_VERSION:-v0.34.0}"

mkdir -p "$DEST"

echo ">>> 下载到: $DEST"
echo ">>> GitHub 加速: ${GH_PROXY:-直连}"
echo ""

# VictoriaMetrics Metrics Datasource
echo "⬇️  victoriametrics-metrics-datasource ${VM_METRICS_VERSION}..."
curl -fSL --progress-bar -o "$DEST/vm-metrics.tar.gz" \
  "${GH_PROXY}https://github.com/VictoriaMetrics/victoriametrics-datasource/releases/download/${VM_METRICS_VERSION}/victoriametrics-metrics-datasource-${VM_METRICS_VERSION}.tar.gz"
echo "   ✅  $(ls -lh "$DEST/vm-metrics.tar.gz" | awk '{print $5}')"

# VictoriaLogs Datasource
echo "⬇️  victoriametrics-logs-datasource ${VM_LOGS_VERSION}..."
curl -fSL --progress-bar -o "$DEST/vm-logs.tar.gz" \
  "${GH_PROXY}https://github.com/VictoriaMetrics/victorialogs-datasource/releases/download/${VM_LOGS_VERSION}/victoriametrics-logs-datasource-${VM_LOGS_VERSION}.tar.gz"
echo "   ✅  $(ls -lh "$DEST/vm-logs.tar.gz" | awk '{print $5}')"

echo ""
echo "✅ 下载完成"
echo "   手动注入到 Grafana PVC:"
echo "   GRAFANA_POD=\$(kubectl -n monitoring get pod -l app.kubernetes.io/name=grafana -o jsonpath='{.items[0].metadata.name}')"
echo "   kubectl cp $DEST/vm-metrics.tar.gz monitoring/\$GRAFANA_POD:/var/lib/grafana/plugins/"
echo "   kubectl cp $DEST/vm-logs.tar.gz monitoring/\$GRAFANA_POD:/var/lib/grafana/plugins/"
echo "   kubectl -n monitoring exec \$GRAFANA_POD -- tar -xzf /var/lib/grafana/plugins/vm-metrics.tar.gz -C /var/lib/grafana/plugins/"
echo "   kubectl -n monitoring exec \$GRAFANA_POD -- tar -xzf /var/lib/grafana/plugins/vm-logs.tar.gz -C /var/lib/grafana/plugins/"
echo "   kubectl -n monitoring exec \$GRAFANA_POD -- rm /var/lib/grafana/plugins/vm-metrics.tar.gz /var/lib/grafana/plugins/vm-logs.tar.gz"
echo "   kubectl -n monitoring rollout restart deployment/vm-grafana"
