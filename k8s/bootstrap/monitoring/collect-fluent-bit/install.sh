#!/usr/bin/env bash
# install.sh -- 安装 Fluent Bit（日志采集）
# 前置: VictoriaLogs 已就绪（victoria-metrics-k8s-stack 提供的 VLSingle）
set -euo pipefail
cd "$(dirname "$0")"

NS="monitoring"
VERSION="0.58.3"
CHART="fluent-bit-${VERSION}.tgz"

kubectl create namespace "$NS" --dry-run=client -o yaml | kubectl apply -f -

# 本地 chart 优先，缺失时从官方仓库拉取
if [ ! -f "$CHART" ]; then
    echo ">> 本地 chart 缺失，下载 $CHART"
    helm repo add fluent https://fluent.github.io/helm-charts >/dev/null 2>&1 || true
    if ! helm pull fluent/fluent-bit --version "$VERSION" -d .; then
        echo ">> helm pull 失败，改用 ghproxy 下载"
        curl -fL --retry 3 -o "$CHART" \
            "https://ghproxy.com/https://github.com/fluent/helm-charts/releases/download/fluent-bit-${VERSION}/fluent-bit-${VERSION}.tgz"
    fi
fi

# 软检查：OTel Collector 未就绪时不阻塞安装，Fluent Bit 会持续重试
kubectl -n "$NS" get svc otel-collector >/dev/null 2>&1 || \
    echo "[WARN] 未找到 Service otel-collector，请先部署 collect-otel"

echo ">> 安装 Fluent Bit ${VERSION} -> ns/${NS}"
helm upgrade --install fluent-bit "./$CHART" \
    --namespace "$NS" \
    --values values-fluent-bit.yaml \
    --wait --timeout 15m

echo ""
echo "============================================"
echo "[OK] Fluent Bit 部署完成"
echo "============================================"
echo ""
echo "   DaemonSet 采集:"
echo "     - 容器日志: /var/log/containers/*.log          (log_source=container)"
echo "     - 节点日志: syslog / kern.log / auth.log / dmesg (log_source=node)"
echo "     - systemd:  k3s/containerd/ssh/cron 等关键 unit (log_source=systemd)"
echo "   可靠性: filesystem buffering -> /var/lib/fluent-bit/data，每输入独立 DB，输出磁盘上限 2G"
echo "   写入: http://otel-collector.monitoring.svc.cluster.local:4318/v1/logs"
echo "   查询: VictoriaLogs 中按 log_source 区分来源，Kubernetes 元数据看 kubernetes.* 属性"
echo ""
echo "   查看 Pod: kubectl -n $NS get pods -l app.kubernetes.io/instance=fluent-bit"
