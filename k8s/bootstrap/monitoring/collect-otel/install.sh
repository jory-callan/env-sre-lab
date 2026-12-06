#!/usr/bin/env bash
# install.sh -- 安装 OpenTelemetry Collector（OTLP 网关）
# 前置: VictoriaMetrics K8s Stack 已就绪（提供 VMSingle / VLSingle）
set -euo pipefail
cd "$(dirname "$0")"

NS="monitoring"
VERSION="0.178.3"
CHART="opentelemetry-collector-${VERSION}.tgz"

kubectl create namespace "$NS" --dry-run=client -o yaml | kubectl apply -f -

# 本地 chart 优先，缺失时从官方仓库拉取
if [ ! -f "$CHART" ]; then
    echo ">> 本地 chart 缺失，下载 $CHART"
    helm repo add open-telemetry https://open-telemetry.github.io/opentelemetry-helm-charts >/dev/null 2>&1 || true
    if ! helm pull open-telemetry/opentelemetry-collector --version "$VERSION" -d .; then
        echo ">> helm pull 失败，改用 ghproxy 下载"
        curl -fL --retry 3 -o "$CHART" \
            "https://ghproxy.com/https://github.com/open-telemetry/opentelemetry-helm-charts/releases/download/opentelemetry-collector-${VERSION}/opentelemetry-collector-${VERSION}.tgz"
    fi
fi

# 软检查：后端未就绪时不阻塞安装，Collector 会持续重试导出
for svc in vmsingle-monitoring vlsingle-monitoring; do
    kubectl -n "$NS" get svc "$svc" >/dev/null 2>&1 || \
        echo "[WARN] 未找到 Service $svc，请先部署 victoria-metrics-k8s-stack"
done

echo ">> 安装 OpenTelemetry Collector ${VERSION} -> ns/${NS}"
helm upgrade --install otel-collector "./$CHART" \
    --namespace "$NS" \
    --values values-otel-collector.yaml \
    --wait --timeout 5m

echo ">> 创建 Gateway API 路由（otel.demo.internal）"
kubectl apply -f gateway-routes.yaml

echo ""
echo "============================================"
echo "[OK] OpenTelemetry Collector 部署完成"
echo "============================================"
echo ""
echo "   集群内: otel-collector.monitoring.svc.cluster.local:4317 / 4318"
echo "   对外:   https://otel.demo.internal  (OTLP/HTTP)"
echo "           otel-grpc.demo.internal:443 (OTLP/gRPC)"
echo "   Metrics -> VMSingle remote write"
echo "   Logs    -> VLSingle /insert/opentelemetry/v1/logs"
echo "   Events  -> VLSingle（k8sobjects receiver 采集 Kubernetes Events）"
echo "   Traces  -> VictoriaTraces VTSingle /insert/opentelemetry/v1/traces"
echo "              http://vtsingle-monitoring.monitoring.svc.cluster.local:10428"
echo "              查询: https://traces.demo.internal/select/jaeger/api/services"
echo ""
echo "   应用接入示例:"
echo "     OTEL_EXPORTER_OTLP_ENDPOINT=http://otel-collector.monitoring.svc.cluster.local:4317"
echo ""
echo "   查看 Pod: kubectl -n $NS get pods -l app.kubernetes.io/instance=otel-collector"
