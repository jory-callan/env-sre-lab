# fluent-bit

节点日志采集：DaemonSet 采集所有容器的 stdout/stderr、节点文件日志和 systemd journal，通过 OTel Collector 写入 VictoriaLogs。

> 使用方式、最佳实践与踩坑清单见 [USAGE_GUIDE.md](USAGE_GUIDE.md)。

## 组件

| 组件 | Chart 版本 | App 版本 | 形态 |
|------|-----------|----------|------|
| Fluent Bit | 0.58.3 | 5.1.3 | DaemonSet |

> 版本为 2026-11-14 查询到的最新版本。chart 包未随仓库提交，`install.sh` 会优先使用本地 tgz，缺失时按固定版本从官方 Helm 仓库拉取。

## 数据流

```
容器 stdout/stderr  /var/log/containers/*.log        ─┐
节点文件日志        /var/log/{syslog,kern.log,auth.log,dmesg} ─┤
systemd journal     关键 unit（k3s/containerd/ssh/...）        ─┘
        │ tail / systemd input + kubernetes/modify filter
        ▼
   Fluent Bit (DaemonSet)
        │ OTLP/HTTP  /v1/logs
        ▼
OTel Collector (Deployment)
        │ OTLP/HTTP
        ▼
VLSingle /insert/opentelemetry/v1/logs
```

## 前置条件

- 已部署 [collect-otel](../collect-otel/README.md)，存在 Service `otel-collector.monitoring:4318`
- 节点容器日志位于 `/var/log/containers/*.log`（k3s / containerd 默认路径）
- systemd 输入需要节点上的 `/var/log/journal` 与 `/run/log/journal`；values 已通过 hostPath 挂载
- 部分节点可能不存在 `syslog` / `kern.log` / `auth.log` / `dmesg`，对应输入无数据但不影响其他输入

## 部署

```bash
cd k8s/bootstrap/monitoring/collect-fluent-bit
bash install.sh
```

## 卸载

```bash
bash uninstall.sh
```

## 配置说明

`values-fluent-bit.yaml`：

- 输入分三类：
  - 容器：`/var/log/containers/*.log`，Tag `kube.*`，DB `kube.db`
  - 节点文件：`syslog` / `kern.log` / `auth.log` / `dmesg`，Tag `node.*`，DB 分别为 `node-syslog.db` / `node-kernel.db` / `node-auth.db` / `node-dmesg.db`
  - systemd：关键 unit（k3s、containerd、ssh、cron、journald、logind、networkd、snapd、chrony、ufw），Tag `host.*`，DB `systemd.db`
- `kubernetes` filter：`Merge_Log On` + `Keep_Log On`，保留 `kubernetes.*` 元数据属性
- `modify` filter：为三类日志分别打上 `log_source=container|node|systemd`；systemd 的 `message` 重命名为 `log`
- `Name opentelemetry`：以 OTLP/HTTP 发送到 `otel-collector:4318/v1/logs`，`Compress gzip`
- `Logs_Body_Key $log`：把原始日志行作为 OTLP body，最终成为 VictoriaLogs 的 `_msg`
- `Logs_Body_Key_Attributes On`：其余字段（含 `kubernetes.*`）作为 OTLP attributes 保留
- 可靠性：filesystem buffering（`Storage.Path /var/lib/fluent-bit/data`）、每个输入独立 position DB、hostPath `/var/lib/fluent-bit` 持久化；输出 `Storage.Total_Limit_Size 2G`、`Retry_Limit False`
- 适配器约定：Fluent Bit 5.1 的 OTel output 无法为每条记录动态生成 pod 级 OTLP Resource，因此 Resource 保持为空，不伪造 `k8s.pod.*`；不使用 Lua 过滤器，也不配置 `Logs_Resource_Metadata_Key`
- `serviceMonitor` 开启（30s）：由 VM Operator 转换为 `VMServiceScrape`，供 VMAgent 采集
- 镜像使用 `docker.io/fluent/fluent-bit`，走内网 docker.io mirror
- `/var/log` 主机路径挂载与 RBAC 由 chart 默认提供；`/var/lib/fluent-bit` 与 `/run/log/journal` 由 values 额外挂载

## 验证

```bash
# Pod 状态
kubectl -n monitoring get pods -l app.kubernetes.io/instance=fluent-bit

# ServiceMonitor 已转换为 VMServiceScrape，且 VMAgent target 为 up
kubectl -n monitoring get vmservicescrape | grep fluent-bit

# 采集指标
kubectl -n monitoring port-forward svc/fluent-bit 2020:2020
curl -s localhost:2020/api/v2/metrics/prometheus | grep fluentbit_output

# Grafana 中查询 VictoriaLogs（LogsQL）
#   log_source:"container"
#   log_source:"node"
#   log_source:"systemd"
```

## 注意事项

- 与 VM Stack 的 `vlagent` 二选一；`values-vmstack.yaml` 已默认关闭 `vlagent`
- 与 kube-prometheus-stack 的 Promtail 同时运行会产生重复日志，部署本目录前应先卸载 Promtail
- 容器日志的 Pod/Namespace 元数据来自 `kubernetes` filter 的日志属性，而不是 OTLP Resource
- 输出目标使用集群内 Service DNS，不经过 Gateway；Gateway 仅供集群外应用直连 OTel 使用

## 原始资源

- Chart: https://github.com/fluent/helm-charts/tree/main/charts/fluent-bit
- VictoriaLogs Fluent Bit 接入文档: https://docs.victoriametrics.com/victorialogs/data-ingestion/fluentbit/
