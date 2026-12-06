# monitoring

`monitoring` 目录下的可观测性组件，统一使用 VictoriaMetrics 生态：

| 目录 | 组件 | 角色 |
|------|------|------|
| [victoria-metrics-k8s-stack](victoria-metrics-k8s-stack/README.md) | VMSingle / VLSingle / VTSingle / VMAgent / VMAlert / Alertmanager / Grafana | 指标、日志、trace 存储 + 查询 + 告警 |
| [collect-otel](collect-otel/README.md) | OTel Collector（Deployment） | OTLP 网关：接收日志/指标/trace，转发到 VM 组件 |
| [collect-fluent-bit](collect-fluent-bit/README.md) | Fluent Bit（DaemonSet） | 采集容器 stdout、节点文件日志、systemd journal |
| [collect-vector](collect-vector/README.md) | Vector（DaemonSet，Helm） | 同样采集容器/节点/systemd，直写 VL 原生 jsonline |

## 数据链路

```
容器 stdout / 节点文件日志 / systemd journal
        │
        ▼
   Fluent Bit（每节点）
        │ OTLP/HTTP :4318
        ▼
   OTel Collector ──┬─ logs   ─> VLSingle :9428 /insert/opentelemetry/v1/logs
                    ├─ metrics ─> VMSingle :8428 /api/v1/write
                    └─ traces  ─> VTSingle :10428 /insert/opentelemetry/v1/traces
        ▲
        │ OTLP
   应用 SDK（直连 logs / metrics / traces）

Kubernetes Events ──> OTel k8sobjects receiver ──> VLSingle
```

- 日志统一带 `log_source=container|node|systemd` 区分来源；Kubernetes 元数据以 `kubernetes.*` 日志属性保留。
- Fluent Bit 的 OTel output 无法为每条记录动态生成 pod 级 Resource，因此日志 Resource 保持为空，不伪造 `k8s.pod.*`。
- OTel 使用 chart 默认的 `kubernetesAttributes` 预设，`k8sattributes` 会注入所有 pipeline。Fluent Bit 5.1 不带 pod 级 Resource，日志的可靠 Pod 信息以 `kubernetes.*` 属性为准；对没有 `k8s.pod.ip`/`k8s.pod.uid` 的日志，`k8sattributes` 可能回退到 connection 关联（即 Fluent Bit Pod）。

## 部署顺序

```bash
bash k8s/bootstrap/monitoring/victoria-metrics-k8s-stack/install.sh
bash k8s/bootstrap/monitoring/collect-otel/install.sh
bash k8s/bootstrap/monitoring/collect-fluent-bit/install.sh
```

前置：`Gateway/infra-gateway/gw` 与 cert-manager `ClusterIssuer/internal-ca` 已就绪。

## 访问入口

| 服务 | 地址 |
|------|------|
| Grafana | https://grafana.demo.internal（admin / admin123） |
| Metrics API | https://metrics.demo.internal |
| Logs API | https://logs.demo.internal |
| Traces API | https://traces.demo.internal |
| OTLP/HTTP | https://otel.demo.internal |
| OTLP/gRPC | otel-grpc.demo.internal:443 |

除 Grafana 外均无认证，仅依赖内网域名，不要暴露到公网。

## 与 kube-prometheus-stack 的关系

本目录只复用 kube-prometheus-stack 的 CRD（`only-install-crd.sh`），不部署完整的 Prometheus / Alertmanager。部署本目录前应卸载 Promtail 等重复采集器，避免日志重复入库。
