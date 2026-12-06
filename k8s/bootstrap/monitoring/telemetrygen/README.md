# telemetrygen

OTel 官方测试数据生成器，用于对比 OpenObserve 与 SigNoz 的 logs / traces 查询体验。

## 数据量

| 类型 | 速率 | service.name | 说明 |
|---|---|---|---|
| logs | 1.5 条/s | `demo-order` | INFO，body `demo order created` |
| logs | 0.5 条/s | `demo-payment` | ERROR，body `demo payment failed` |
| traces | 0.2 条/s | `demo-order` | 每条 3 个 child span，span 50ms |

合计日志 2 条/s，资源占用约 30m CPU / 100Mi 内存。

## 链路

```
telemetrygen ──OTLP gRPC:4317──> otel-collector
                                 ├─> VictoriaLogs / VictoriaTraces
                                 ├─> OpenObserve  192.168.5.111:5080
                                 └─> SigNoz       192.168.5.111:4318
```

## 部署

```bash
bash k8s/bootstrap/monitoring/telemetrygen/install.sh
```

前置：otel-collector 已就绪。

## 调整速率

改 [manifests.yaml](manifests.yaml) 里对应容器的 `--rate`，再执行一次 `install.sh`（`kubectl apply` 会滚动更新）。

## 卸载

```bash
bash k8s/bootstrap/monitoring/telemetrygen/uninstall.sh
```

## 注意

- 使用的镜像 tag 是 `latest`（`0.163.2` 在仓库里不存在）
- trace 是每个 service 独立生成的，不构成 A 调 B 的关联链路；日志的 trace_id 也不与真实 span 对应
- 只用 logs / traces，不生成 metrics
