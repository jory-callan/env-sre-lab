# opentelemetry-collector

OpenTelemetry 接入网关：接收 Fluent Bit 与应用的 OTLP 日志、指标、trace，以及 Kubernetes Events，分别写入 VictoriaLogs、VictoriaMetrics 和 VictoriaTraces。

> 使用方式、最佳实践与踩坑清单见 [USAGE_GUIDE.md](USAGE_GUIDE.md)。

## 组件

| 组件 | Chart 版本 | App 版本 | 形态 |
|------|-----------|----------|------|
| OpenTelemetry Collector | 0.178.3 | 0.163.2 | Deployment（单副本） |

> 版本为 2026-11-14 查询到的最新版本。chart 包未随仓库提交，`install.sh` 会优先使用本地 tgz，缺失时按固定版本从官方 Helm 仓库拉取。

## 数据流

| 信号 | 入口 | 处理 | 出口 |
|------|------|------|------|
| Fluent Bit / 应用日志 | `otlp` receiver | `k8s_attributes`（预设注入）→ `memory_limiter` → `batch` | `vlsingle-monitoring:9428/insert/opentelemetry/v1/logs` |
| Kubernetes Events | `k8sobjects` receiver（预设自动追加） | `k8s_attributes`（预设注入）→ `memory_limiter` → `batch` | `vlsingle-monitoring:9428/insert/opentelemetry/v1/logs` |
| OTLP metrics / Collector 自身指标 | `otlp` + `prometheus` receiver | `k8s_attributes` → `memory_limiter` → `batch` | `vmsingle-monitoring:8428/api/v1/write`（Prometheus remote write） |
| OTLP traces | `otlp` receiver | `k8s_attributes` → `memory_limiter` → `batch` | `vtsingle-monitoring:10428/insert/opentelemetry/v1/traces` |

- OTel 保持 chart 默认：`kubernetesAttributes` 预设会把 `k8s_attributes` 注入所有 pipeline，不做来源特判或 transform。
- 已知限制：Fluent Bit 日志不带 `k8s.pod.ip`/`k8s.pod.uid`，`k8s_attributes` 会回退到 connection 关联，可能把日志标记成 Fluent Bit Pod。日志的准确 Pod 信息应以 `kubernetes.*` 属性为准。
- 三个 exporter 均配置 `retry_on_failure` 与 `sending_queue`（queue_size 10000）。

## 前置条件

- Helm 4.0+（OpenTelemetry Collector chart 0.178.3 要求；Helm 3 无法渲染该 chart）
- 已部署 `victoria-metrics-k8s-stack`，存在 Service：
  - `vmsingle-monitoring.monitoring:8428`
  - `vlsingle-monitoring.monitoring:9428`
  - `vtsingle-monitoring.monitoring:10428`
- 已开启 ServiceMonitor（30s），由 VM Operator 转换为 `VMServiceScrape` 供 VMAgent 采集

## 部署

```bash
cd k8s/bootstrap/monitoring/collect-otel
bash install.sh
```

## 卸载

```bash
bash uninstall.sh
```

## Gateway 暴露

`gateway-routes.yaml` 通过 `Gateway/infra-gateway/gw` 暴露，证书由 cert-manager `internal-ca` 自动签发（`*.demo.internal`）：

| 协议 | 地址 | 后端 |
|------|------|------|
| OTLP/HTTP | https://otel.demo.internal/v1/logs | otel-collector:4318 |
| OTLP/gRPC | otel-grpc.demo.internal:443 | otel-collector:4317 |

HTTPRoute 与 GRPCRoute 同名 `otel-collector`，都挂在 `monitoring` 命名空间。入口无认证，仅依赖内网域名。

## 应用接入

集群内直接指向 Service，或通过 Gateway 域名接入：

```bash
# 集群内
OTEL_EXPORTER_OTLP_ENDPOINT=http://otel-collector.monitoring.svc.cluster.local:4317
# 通过 Gateway（HTTPS）
OTEL_EXPORTER_OTLP_ENDPOINT=https://otel.demo.internal
```

按信号拆分：

```bash
OTEL_EXPORTER_OTLP_METRICS_ENDPOINT=http://otel-collector.monitoring.svc.cluster.local:4318/v1/metrics
OTEL_EXPORTER_OTLP_LOGS_ENDPOINT=http://otel-collector.monitoring.svc.cluster.local:4318/v1/logs
OTEL_EXPORTER_OTLP_TRACES_ENDPOINT=http://otel-collector.monitoring.svc.cluster.local:4318/v1/traces
```

metrics/traces 的 `k8s_attributes` 依赖上报数据中的 `k8s.pod.ip` / `k8s.pod.uid` 等资源属性；SDK 开启 `k8s` resource detector 或在 Pod 内运行时通常会自动带上。日志 pipeline 不使用该处理器。

## 配置说明

`values-otel-collector.yaml`：

- 镜像必须是 contrib 发行版，`prometheus_remote_write` / `k8s_attributes` 不在 k8s/core 发行版中
- `jaeger: null` / `zipkin: null`：关闭 chart 默认的非 OTLP 接收器
- `presets.kubernetesAttributes.enabled: true`：使用 chart 默认预设，自动注入 `k8s_attributes` processor、RBAC，并应用到所有 pipeline
- `presets.kubernetesEvents.enabled: true`：自动追加 `k8sobjects` receiver，采集 `events.k8s.io/v1` Events
- `resource_constant_labels.included: ["*"]`：把 Pod/Namespace 等资源属性转成指标常量标签
- 只开启 OTLP 与 metrics 端口，Jaeger/Zipkin 端口关闭
- `memory_limiter` 按 `resources.limits.memory` 的 80% 限流
- ServiceMonitor 开启（30s）

## 验证

```bash
# Pod 状态
kubectl -n monitoring get pods -l app.kubernetes.io/instance=otel-collector

# 健康检查
kubectl -n monitoring port-forward svc/otel-collector 13133:13133
curl -s localhost:13133

# 自身指标
kubectl -n monitoring port-forward svc/otel-collector 8888:8888
curl -s localhost:8888/metrics | grep otelcol_exporter

# ServiceMonitor -> VMServiceScrape，VMAgent target 为 up
kubectl -n monitoring get vmservicescrape | grep otel-collector
kubectl -n monitoring port-forward svc/vmagent-monitoring 8429:8429
curl -s localhost:8429/targets | grep otel-collector

# logs / events：VictoriaLogs 查询 log_source 与 Kubernetes Events
# traces：通过 traces.demo.internal 或 VTSingle 查询
curl -sk --resolve traces.demo.internal:443:192.168.5.250 \
  https://traces.demo.internal/select/jaeger/api/services

# metrics：VMSingle 查询（写入后约 30s 才可见，VM 默认 30s latency offset）
curl -sk --resolve metrics.demo.internal:443:192.168.5.250 \
  'https://metrics.demo.internal/api/v1/query?query=up'
```

## 注意事项

- Collector 单副本，重启期间 OTLP 上报会失败；生产环境建议增加副本并配合 Service 负载均衡
- Fluent Bit 日志的 OTLP Resource 为空，Pod 信息在 `kubernetes.*` 日志属性中；不要通过 `k8sattributes` 关联
- logs pipeline 保持通用，不做事件转换/脱敏；需要过滤时优先在 Fluent Bit 侧或 SDK 侧处理
- ServiceMonitor 会被 VMAgent / Prometheus 自动发现；若同时部署两套监控栈，指标会重复采集
- Kubernetes Events 的 body 是结构化对象，VictoriaLogs 的 `_msg` 可能显示缺失提示，但字段完整
- 日志采集由同目录的 [collect-fluent-bit](../collect-fluent-bit/README.md) 负责，本组件只处理应用主动上报的 OTLP 日志

## 原始资源

- Chart: https://github.com/open-telemetry/opentelemetry-helm-charts/tree/main/charts/opentelemetry-collector
- VictoriaLogs OpenTelemetry 接入文档: https://docs.victoriametrics.com/victorialogs/data-ingestion/opentelemetry/
- VictoriaTraces 文档: https://docs.victoriametrics.com/victoriatraces/
