# vector

节点日志采集：DaemonSet 采集所有容器的 stdout/stderr、节点文件日志和 systemd journal，通过 VictoriaLogs 原生 JSON stream API 写入 VLSingle。

默认采集范围与 [collect-fluent-bit](../collect-fluent-bit/) 保持一致（容器 + 节点文件 + systemd journal），区别是 Vector 侧负责解析和路由，且直接写 VL，不经过 OTel Collector。

安装方式与 Fluent Bit 一致：使用 Helm chart（`vectordotdev/vector`，chart 版本 0.61.0）。

> 使用方式、最佳实践与踩坑清单见 [USAGE_GUIDE.md](USAGE_GUIDE.md)。

## 组件

| 组件 | 版本 | 形态 |
|------|------|------|
| Vector | 0.61.0（stable） | DaemonSet |

镜像：`docker.io/timberio/vector:0.61.0-debian`。

## 数据流

```
容器 stdout/stderr  /var/log/pods                        ─┐
节点文件日志        /var/log/{syslog,kern.log,auth.log,dmesg} ─┤
systemd journal     关键 unit（k3s/containerd/ssh/...）        ─┘
        │ kubernetes_logs / file / journald source
        ▼
   Vector（DaemonSet，ns/monitoring）
        │ HTTP → /insert/jsonline（VL 原生 JSON stream API）
        ▼
VLSingle monitoring/vlsingle-monitoring:9428
        │
        ▼
https://logs.demo.internal/select/vmui/
```

Vector 没有 VictoriaLogs 原生 sink。VL 支持的协议里，`/insert/jsonline` 是 VL 原生 JSON stream API，最贴近原生；Elasticsearch sink 属于兼容入口，不作为默认。

## 命名约定

只统一**文件夹**前缀，资源名不需要统一前缀：

- 采集器目录：`collect-fluent-bit` / `collect-otel` / `collect-vector`
- 临时测试目录：`test-` 开头，例如 `test-vlogs-vector`；测试目录内的 K8s 资源统一 `test-` 前缀
- 生产组件放 `monitoring` 命名空间

## 前置条件

- 已部署 [victoria-metrics-k8s-stack](../victoria-metrics-k8s-stack/)，存在 Service `vlsingle-monitoring.monitoring:9428`
- 节点容器日志位于 `/var/log/pods`（k3s / containerd 默认路径）
- systemd 输入需要节点上的 `/run/log/journal`；values 已通过 hostPath 挂载
- 部分节点可能不存在 `syslog` / `kern.log` / `auth.log` / `dmesg`，对应文件无数据但不影响其他输入

## 部署

```bash
cd k8s/bootstrap/monitoring/collect-vector
bash install.sh
```

## 卸载

```bash
bash uninstall.sh
```

卸载会删除 Vector 的 DaemonSet、ConfigMap、ServiceAccount 和 ClusterRole/Binding。
节点上的 `/var/lib/vector`（checkpoint 和磁盘缓冲）会保留，按需手动清理：

```bash
rm -rf /var/lib/vector
```

## 配置说明

`values-vector.yaml`（Helm values）：

- `role: Agent`：生成 DaemonSet
- `kubernetes_logs`：读取 `/var/log/pods`，自动补 `kubernetes.*` 元数据，`self_node_name` 取自 `spec.nodeName`
- `file`：采集 `/var/log/{syslog,kern.log,auth.log,dmesg}`，`read_from = "end"` 与 Fluent Bit 的 `Read_from_Head Off` 一致
- `journald`：`include_units` 限定关键 unit，`since_now = true` 对应 Fluent Bit 的 `Read_From_Tail On`
- `remap`：分别为容器日志、节点日志和 journal 添加 `log_source=container|node|systemd`
- 三个 `http` sink：
  - 容器：`_stream_fields=kubernetes.pod_name,kubernetes.pod_namespace,kubernetes.container_name`
  - 节点文件：`_stream_fields=file`
  - journal：`_stream_fields=unit`
  - 统一 `_msg_field=message`、`_time_field=timestamp`、gzip、newline-delimited JSON
- 可靠性：`data_dir=/var/lib/vector`（hostPath），`request.retry_max_duration_secs=300`
- chart 默认已挂载 `/var/log`、`/var/lib`（只读），额外挂载 `/run/log/journal` 和 `/var/lib/vector`
- 修改 values 后执行 `bash install.sh`（`helm upgrade`）即可，chart 会通过 checksum 自动滚动 Pod

## 验证

```bash
# Pod 状态
kubectl -n monitoring get pods -l app.kubernetes.io/instance=vector

# 运行日志（确认无配置错误）
kubectl -n monitoring logs ds/vector --tail=30

# 查询 VL
curl -k --resolve logs.demo.internal:443:192.168.5.250 \
  'https://logs.demo.internal/select/logsql/query?query=log_source%3A%3Dcontainer&limit=5'
```
