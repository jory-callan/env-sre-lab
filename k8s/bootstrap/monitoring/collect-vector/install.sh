#!/usr/bin/env bash
# install.sh -- 安装 Vector（日志采集 DaemonSet，Helm 方式）
# 前置: VictoriaLogs 已就绪（victoria-metrics-k8s-stack 提供的 VLSingle）
set -euo pipefail
cd "$(dirname "$0")"

NS="monitoring"
VERSION="0.61.0"
CHART="vector-${VERSION}.tgz"

kubectl get ns "$NS" >/dev/null 2>&1 || {
    echo "[ERROR] 命名空间 $NS 不存在，请先部署 victoria-metrics-k8s-stack" >&2
    exit 1
}

# 本地 chart 优先，缺失时从官方仓库拉取
if [ ! -f "$CHART" ]; then
    echo ">> 本地 chart 缺失，下载 $CHART"
    helm repo add vector https://helm.vector.dev >/dev/null 2>&1 || true
    if ! helm pull vector/vector --version "$VERSION" -d .; then
        echo ">> helm pull 失败，改用 gh-proxy 下载"
        curl -fL --retry 3 -o "$CHART" \
            "https://gh-proxy.com/https://github.com/vectordotdev/helm-charts/releases/download/vector-${VERSION}/vector-${VERSION}.tgz"
    fi
fi

# 软检查：VLSingle 未就绪时不阻塞安装，Vector 会持续重试
kubectl -n "$NS" get svc vlsingle-monitoring >/dev/null 2>&1 || \
    echo "[WARN] 未找到 Service vlsingle-monitoring，请先部署 VictoriaLogs"

echo ">> 安装 Vector ${VERSION} -> ns/${NS}"
helm upgrade --install vector "./$CHART" \
    --namespace "$NS" \
    --values values-vector.yaml \
    --wait --timeout 15m

echo ""
echo "============================================"
echo "[OK] Vector 部署完成"
echo "============================================"
echo ""
echo "   DaemonSet 采集:"
echo "     - 容器日志: /var/log/pods                         (log_source=container)"
echo "     - 节点日志: syslog / kern.log / auth.log / dmesg  (log_source=node)"
echo "     - systemd:  k3s/containerd/ssh/cron 等关键 unit    (log_source=systemd)"
echo "   写入: http://vlsingle-monitoring.monitoring:9428/insert/jsonline"
echo "   查询: VictoriaLogs 按 log_source 区分来源"
echo ""
echo "   查看 Pod: kubectl -n $NS get pods -l app.kubernetes.io/instance=vector"
