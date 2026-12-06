#!/bin/bash
# install-dashboards.sh — 把本目录下的 Dashboard JSON 导入 Grafana
# 用法: bash install-dashboards.sh [命名空间]
# 原理: JSON 打成 ConfigMap 并打 grafana_dashboard=1 标签，
#       Grafana 的 dashboard sidecar 会自动写入并加载。
# 说明: Grafana 12+ 的 schema v2（apiVersion: dashboard.grafana.app/v2）
#       只能走 provisioning 加载，无法通过 UI 的 Import 导入。
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
NAMESPACE="${1:-monitoring}"
# Grafana sidecar 的落盘目录（与 values 里 sidecar.dashboards.folder 一致）
SIDECAR_FOLDER="${SIDECAR_FOLDER:-/var/lib/grafana/dashboards/default}"

echo ">>> 导入离线 Dashboard 到命名空间: $NAMESPACE"
echo ""

count=0
while IFS= read -r dash; do
  rel="${dash#"$DIR"/}"
  sub="$(dirname "$rel")"
  cm="vm-dash-$(basename "$dash" .json | tr '[:upper:]_' '[:lower:]-' | tr -cd 'a-z0-9-')"

  kubectl -n "$NAMESPACE" create configmap "$cm" \
    --from-file="$(basename "$dash")=$dash" \
    --dry-run=client -o yaml | kubectl apply -f -
  kubectl -n "$NAMESPACE" label configmap "$cm" grafana_dashboard=1 --overwrite >/dev/null

  # 子目录名作为 Grafana 文件夹：侧车据此把文件放进对应子目录
  if [ "$sub" != "." ]; then
    kubectl -n "$NAMESPACE" annotate configmap "$cm" \
      "k8s-sidecar-target-directory=$SIDECAR_FOLDER/$sub" --overwrite >/dev/null
    echo "   ✅ $cm  (文件夹: $sub)"
  else
    echo "   ✅ $cm"
  fi
  count=$((count + 1))
done < <(find "$DIR" -type f -name '*.json')

if [ "$count" -eq 0 ]; then
  echo "❌ 未找到任何 *.json"
  exit 1
fi

echo ""
echo "✅ 已导入 $count 个 Dashboard，Grafana sidecar 将在数秒内自动加载"
echo "   kubectl -n $NAMESPACE get configmap -l grafana_dashboard=1"
