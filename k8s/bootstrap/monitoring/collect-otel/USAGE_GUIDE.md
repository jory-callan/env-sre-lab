# OpenTelemetry Collector 使用指南、最佳实践与踩坑手册

本文面向在本仓库环境中实际维护 Collector 的人，重点说明“怎么接、怎么改、怎么排错”。基础安装信息见 [README.md](README.md)。

## 1. 角色与部署形态

当前形态：**Deployment 网关（gateway）**，单副本。

```
Fluent Bit ─┐
            ├─ OTLP/HTTP :4318 ─┐
应用 SDK ───┘                    ├─> OTel Collector ─┬─> VictoriaLogs（日志 + Events）
            OTLP/gRPC :4317 ────┘                    ├─> VictoriaMetrics（指标）
                                                      └─> VictoriaTraces（trace）
Kubernetes Events ── k8sobjects receiver ────────────┘
```

为什么不是 DaemonSet：

- 日志采集已由 Fluent Bit 负责，Collector 不需要在每个节点读文件。
- 网关形态便于应用统一配置一个 OTLP 地址，也便于集中做脱敏、限流、路由。
- 如果未来要做 `k8sattributes` 之外的节点级采集（hostmetrics、filelog），再单独部署 DaemonSet agent，不要和网关混在一个 release 里。

## 2. 配置模型

`values-otel-collector.yaml` 的 `config` 就是 Collector 的 YAML 配置：

| 段 | 作用 |
|----|------|
| `receivers` | 数据入口：`otlp`、`prometheus`（抓自身指标）；Kubernetes Events 由预设追加 `k8sobjects` |
| `processors` | `memory_limiter`、`batch`、手动定义的 `k8s_attributes`（仅 metrics/traces） |
| `exporters` | `prometheus_remote_write/vmsingle`、`otlp_http/victorialogs`、`otlp_http/victoriatraces` |
| `extensions` | `health_check` |
| `service.pipelines` | 按 signals 组装 receiver → processor → exporter |

修改后：

```bash
cd k8s/bootstrap/monitoring/collect-otel
bash install.sh
kubectl -n monitoring rollout status deploy/otel-collector
```

配置通过 ConfigMap 挂载，chart 会加 checksum 注解，配置变化会自动触发滚动更新。

查看 Collector 最终生效的配置：

```bash
kubectl -n monitoring exec deploy/otel-collector -- cat /conf/relay.yaml
```

## 3. 应用接入方式

### 3.1 集群内应用（推荐）

```bash
OTEL_EXPORTER_OTLP_ENDPOINT=http://otel-collector.monitoring.svc.cluster.local:4317
```

按信号拆分：

```bash
OTEL_EXPORTER_OTLP_METRICS_ENDPOINT=http://otel-collector.monitoring.svc.cluster.local:4318/v1/metrics
OTEL_EXPORTER_OTLP_LOGS_ENDPOINT=http://otel-collector.monitoring.svc.cluster.local:4318/v1/logs
OTEL_EXPORTER_OTLP_TRACES_ENDPOINT=http://otel-collector.monitoring.svc.cluster.local:4317
```

### 3.2 集群外应用（经 Gateway）

| 协议 | 地址 |
|------|------|
| OTLP/HTTP | `https://otel.demo.internal` |
| OTLP/gRPC | `otel-grpc.demo.internal:443` |

```bash
OTEL_EXPORTER_OTLP_ENDPOINT=https://otel.demo.internal
```

证书由 cert-manager `internal-ca` 签发，客户端需要信任内部 CA 或使用 `--resolve` + `-k` 做临时验证。

### 3.3 手工发送一条 OTLP 日志（验证用）

```bash
TS=$(date +%s%N)
curl -sk --resolve otel.demo.internal:443:192.168.5.250 \
  -H 'Content-Type: application/json' \
  -X POST https://otel.demo.internal/v1/logs \
  -d "{
    \"resourceLogs\": [{
      \"resource\": {\"attributes\": [{\"key\": \"service.name\", \"value\": {\"stringValue\": \"manual-test\"}}]},
      \"scopeLogs\": [{\"logRecords\": [{
        \"timeUnixNano\": \"$TS\",
        \"body\": {\"stringValue\": \"hello from otel guide\"}
      }]}]
    }]
  }"
```

返回 `{"partialSuccess":{}}` 且 HTTP 200 表示 Collector 已接收。随后在 VictoriaLogs 查询 `"hello from otel guide"`。

## 4. 常见变更场景

### 4.1 新增或调整 exporter

traces 已接入 VictoriaTraces，当前配置：

```yaml
exporters:
  otlp_http/victoriatraces:
    traces_endpoint: http://vtsingle-monitoring.monitoring.svc.cluster.local:10428/insert/opentelemetry/v1/traces
    compression: gzip
    retry_on_failure:
      enabled: true
      max_elapsed_time: 0
    sending_queue:
      enabled: true
      queue_size: 10000

service:
  pipelines:
    traces:
      receivers: [otlp]
      processors: [k8s_attributes, memory_limiter, batch]
      exporters: [otlp_http/victoriatraces]
```

新增 exporter 时，三个 exporter 都应保留 `retry_on_failure` 与 `sending_queue`，避免下游抖动直接丢数据。

### 4.2 新增处理器

顺序原则：**memory_limiter 永远放第一个，batch 永远放最后一个**。

```yaml
processors:
  memory_limiter:
    check_interval: 5s
    limit_percentage: 80
    spike_limit_percentage: 25
  batch: {}
  resource:
    attributes:
      - key: deployment.environment
        value: lab
        action: upsert
```

`resource` 处理器会改 resource attributes，而不是单条日志字段。

### 4.3 按条件丢弃日志

```yaml
processors:
  filter/health:
    error_mode: ignore
    logs:
      log_record:
        - 'IsMatch(body, ".*(healthz|readiness).*")'
```

注意 `filter` 的 OTTL 语法不需要在 values 里转义，但 YAML 引号要正确。

### 4.4 多副本

```yaml
replicaCount: 2
```

- OTLP/HTTP 是无状态请求，K8s Service 轮询即可。
- OTLP/gRPC 是长连接，单个客户端会固定连一个 Pod；多副本时故障切换依赖客户端重连，不会自动切走已有连接。
- 多个 Collector 副本不要同时开启 `tail_sampling` 之类的有状态处理器，除非使用负载均衡 exporter 并保证同一 trace 落到同一实例。

## 5. 最佳实践

### 5.1 镜像与发行版

- 必须使用 **contrib** 发行版（`otel/opentelemetry-collector-contrib`），因为 `prometheus_remote_write`、`k8sattributes` 等组件不在 core/k8s 发行版中。
- 镜像 tag 与 chart 的 `appVersion` 对齐（当前 0.163.2）。
- 内网环境优先使用 `docker.io/otel/opentelemetry-collector-contrib`，走现有 registry mirror。

### 5.2 资源与限流

```yaml
resources:
  requests:
    cpu: 50m
    memory: 256Mi
  limits:
    cpu: 500m
    memory: 512Mi
```

- `memory_limiter.limit_percentage` 按 **limits.memory** 的百分比计算；不设 limits 时该配置没有意义。
- 单节点 lab 的 CPU request 很低，日志量上来后需要同步提高，否则会 CPU throttling。
- 生产环境建议 request 至少 `200m`，并配合 HPA 或固定多副本。

### 5.3 队列与重试

三个 exporter 都显式配置了：

- `retry_on_failure.enabled: true`，`max_elapsed_time: 0` 表示一直重试；
- `sending_queue.enabled: true`，`queue_size: 10000`。

这些队列在内存中，下游短时不可用会重试，可能造成重复数据（at-least-once）。需要严格不丢时，给 exporter 配置 persistent queue（WAL），并把 WAL 放到 PVC；当前未配置持久化队列，Collector 重启期间未发出的数据会丢失。

### 5.4 k8sattributes 的正确用法

- 使用 chart 默认的 `presets.kubernetesAttributes`，`k8s_attributes` 会被注入 metrics、logs、traces 三条 pipeline。
- `k8s_attributes` 依赖上报数据里的 `k8s.pod.ip` 或 `k8s.pod.uid` 才能关联 Pod。
- SDK 在 Pod 内运行时通常会自动带 `k8s.pod.ip`；如果应用只传了业务字段，则处理器无法补全。
- Fluent Bit 采集的日志不带可关联的 `k8s.pod.ip`，会走 connection 回退，可能被标记成 Fluent Bit Pod。日志的准确 Pod 信息以 `kubernetes.*` 日志属性为准；不要把 `k8sattributes` 的结果当作 Fluent Bit 日志的权威 Pod 身份。
- 不要开启 `extractAllPodLabels`，标签基数会迅速膨胀到 VictoriaMetrics / VictoriaLogs。
- **经 Gateway 进入的 metrics/traces 请求源 IP 是 Envoy Pod**，`k8s_attributes` 会把它识别成 Envoy 的 Pod。集群外客户端应自己在 resource attributes 里带上服务标识，不要依赖 Collector 补 Pod 信息。

### 5.5 指标标签

`prometheus_remote_write` 的 `resource_constant_labels` 会把 resource attributes 变成指标常量标签：

```yaml
resource_constant_labels:
  included: ["*"]
  excluded: ["service.name", "service.instance.id", "service.namespace"]
```

- `service.name` 已经映射到 `job`，重复保留会产生冗余标签。
- `included: ["*"]` 等价于旧版的 `resource_to_telemetry_conversion.enabled: true`。
- 高基数属性（如 `k8s.pod.uid`、自定义 request id）不要包含进来。

### 5.6 安全

- Gateway 入口目前没有认证，只依赖内网域名。不要把 `otel.demo.internal` 暴露到公网。
- 如需认证，可增加 `basicauth` / `bearertoken` extension 或 OAuth2，或在上层网关做鉴权。
- 限制 OTLP 端口只对可信命名空间开放，建议补 NetworkPolicy。
- 开启 `health_check` 并保留 readiness/liveness 探针。

### 5.7 可观测性

```bash
# 健康检查
kubectl -n monitoring port-forward svc/otel-collector 13133:13133
curl -s localhost:13133

# 内部指标
kubectl -n monitoring port-forward svc/otel-collector 8888:8888
curl -s localhost:8888/metrics | grep -E "otelcol_exporter_(sent|send_failed)"
```

重点关注：

| 指标 | 含义 |
|------|------|
| `otelcol_exporter_sent_log_records` | 成功发送日志条数 |
| `otelcol_exporter_send_failed_log_records` | 发送失败条数 |
| `otelcol_exporter_queue_size` | 发送队列积压 |
| `otelcol_processor_batch_batch_send_size` | 批大小分布 |
| `otelcol_receiver_refused_*` | 接收端拒绝量 |

## 6. 踩坑指南

### 坑 1：镜像选错，启动时报未知组件

现象：

```
unknown type: "prometheusremotewrite"
```

原因：用了 `otel/opentelemetry-collector` 或 k8s 发行版。  
修复：改用 contrib 镜像，并把 `command.name` 设为 `otelcol-contrib`。

### 坑 2：新版本组件改名

chart 0.178.3 / Collector 0.163 起，部分组件名改为下划线形式：

| 旧名 | 新名 |
|------|------|
| `otlphttp` | `otlp_http` |
| `prometheusremotewrite` | `prometheus_remote_write` |
| `k8sattributes` | `k8s_attributes`（当前 values 手动定义） |

继续用旧名会收到 deprecation 警告，并由 chart 自动改写；未来版本会移除自动改写。当前 values 已使用新名。

### 坑 3：`resource_to_telemetry_conversion` 已废弃

日志会出现：

```
resource_to_telemetry_conversion is deprecated; use resource_constant_labels instead
```

新写法：

```yaml
resource_constant_labels:
  included: ["*"]
  excluded: ["service.name", "service.instance.id", "service.namespace"]
```

### 坑 4：`jaeger` / `zipkin` 接收器仍然启动

chart 默认配置里有 `jaeger`、`zipkin`。只关端口不会移除 receiver，必须显式置空：

```yaml
config:
  receivers:
    jaeger: null
    zipkin: null
```

Helm 对 list 是替换而不是合并，pipeline 也要完整写出。

### 坑 5：日志正文为空

Fluent Bit 使用 `Logs_Body_Key $log`，如果 Fluent Bit 侧 `Keep_Log Off`，`log` 字段不存在，正文会为空。  
Fluent Bit 与 OTel 的配置要一起检查，不能只看一侧。

### 坑 6：VictoriaLogs 写入 404

VictoriaLogs 的 OTLP 路径是：

```
/insert/opentelemetry/v1/logs
```

不是 `/v1/logs`，也不是 `/opentelemetry/v1/logs`。写错会持续 404，Collector 日志里出现 `send_failed`。

### 坑 7：Gateway 上 HTTPRoute 与 GRPCRoute 同域名冲突

HTTPRoute 与 GRPCRoute 使用同一 hostname 时，Envoy Gateway 会报：

```
Overlapping match conditions with route(s): GRPCRoute ...
```

虽然仍可能转发，但行为不确定。当前拆分为：

- `otel.demo.internal` → HTTPRoute → 4318
- `otel-grpc.demo.internal` → GRPCRoute → 4317

### 坑 8：通过 Gateway 的 metrics/traces 被标记成 Envoy Pod

见 5.4。集群外接入不要依赖 `k8sattributes` 补全业务 Pod 信息；Fluent Bit 日志的准确 Pod 身份以 `kubernetes.*` 属性为准。

### 坑 9：ServiceMonitor 导致 Helm 安装失败

只有集群没有 `monitoring.coreos.com/v1` CRD 时，开启 ServiceMonitor 才会安装失败：

```
no matches for kind "ServiceMonitor" in version "monitoring.coreos.com/v1"
```

当前 VM Stack 的 `install.sh` 已先安装 Prometheus Operator CRD，`serviceMonitor.enabled: true`（30s）可正常工作，并由 VM Operator 转换成 `VMServiceScrape`。

### 坑 10：Helm release 卡在 pending-upgrade

如果在 `--wait` 期间中断（Ctrl-C、网络断开、Pod 长时间未就绪），release 可能停在 `pending-upgrade`，后续 upgrade 报：

```
another operation (install/upgrade/rollback) is in progress
```

处理：

```bash
helm -n monitoring history otel-collector
helm -n monitoring uninstall otel-collector
bash install.sh
```

Collector 无状态、无 PVC，直接重装是最干净的恢复方式。

### 坑 11：单副本重启导致上报失败

单副本滚动更新时，应用会短暂遇到连接拒绝。需要无缝升级时：

- 增加副本数；
- 或使用 `maxUnavailable: 0` + `maxSurge: 1` 的滚动策略；
- 客户端 SDK 开启重试和队列。

### 坑 12：给 logs pipeline 加 `k8sattributes`

日志 pipeline 当前是 `otlp → memory_limiter → batch → VictoriaLogs`。Fluent Bit 日志的 Resource 为空，且不带 `k8s.pod.ip`，加 `k8s_attributes` 既关联不到 Pod，还会把日志错误地关联成 Fluent Bit / Envoy 自身。  
保持 logs pipeline 通用：Pod 信息从日志属性 `kubernetes.*` 取，不要在 OTel 侧做来源特判或 transform。

## 7. 排障速查

```bash
# Pod / 事件
kubectl -n monitoring get pods -l app.kubernetes.io/instance=otel-collector
kubectl -n monitoring describe pod -l app.kubernetes.io/instance=otel-collector

# 配置与启动错误
kubectl -n monitoring logs deploy/otel-collector --tail=100

# 最终生效配置
kubectl -n monitoring exec deploy/otel-collector -- cat /conf/relay.yaml

# 健康检查
kubectl -n monitoring port-forward svc/otel-collector 13133:13133
curl -s localhost:13133

# 导出指标
kubectl -n monitoring port-forward svc/otel-collector 8888:8888
curl -s localhost:8888/metrics | grep -E "sent_log|send_failed|queue_size"

# ServiceMonitor 转换与采集目标
kubectl -n monitoring get vmservicescrape | grep otel-collector
kubectl -n monitoring port-forward svc/vmagent-monitoring 8429:8429
curl -s localhost:8429/targets | grep otel-collector

# trace 查询（VictoriaTraces 的 Jaeger 兼容接口）
curl -sk --resolve traces.demo.internal:443:192.168.5.250 \
  https://traces.demo.internal/select/jaeger/api/services

# Kubernetes Events 已写入 VictoriaLogs，按事件字段查询
# metrics 写入后约 30s 才可见（VM 默认 30s latency offset）

# 端到端：手工发一条 OTLP 日志
# 见 3.3，然后在 VictoriaLogs 查询 "hello from otel guide"
```

## 8. 相关文件

- [values-otel-collector.yaml](values-otel-collector.yaml)：Collector 配置
- [gateway-routes.yaml](gateway-routes.yaml)：HTTPRoute / GRPCRoute
- [README.md](README.md)：安装与架构概览
- [../collect-fluent-bit/USAGE_GUIDE.md](../collect-fluent-bit/USAGE_GUIDE.md)：上游采集端配置
