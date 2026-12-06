# Vector 使用指南、最佳实践与踩坑手册

## 1. 角色与链路

Vector 在本环境中是节点级日志采集器（DaemonSet），负责：

1. 采集所有命名空间容器的 stdout/stderr（`kubernetes_logs`）
2. 采集节点文件日志（`file`）
3. 采集 systemd journal 关键 unit（`journald`）
4. 解析、过滤、打标签后写入 VictoriaLogs

```
sources ──> transforms（remap/VRL）──> sinks（http jsonline）──> VLSingle
```

与 Fluent Bit 的关系：**同一节点二选一**，不要同时 tail 同一批容器日志，否则 VL 会出现双份数据。

## 2. 配置模型

| 段 | 作用 | 本环境取值 |
|----|------|-----------|
| `[sources.*]` | 输入 | `k8s` / `node` / `journal` |
| `[transforms.*]` | 解析、过滤、加字段 | `remap`（VRL） |
| `[sinks.*]` | 输出 | `http` + `/insert/jsonline` |
| `data_dir` | checkpoint 与磁盘缓冲 | `/var/lib/vector`（hostPath） |

关键点：

- Vector 字段名是规范化的 `message` / `timestamp`，不是 Fluent Bit 的 `log` / `time`
- `kubernetes_logs` 的命名空间字段是 `kubernetes.pod_namespace`，不是 `kubernetes.namespace_name`
- Vector 没有 VL 原生 sink，`http` sink 必须配 `encoding.codec=json` + `framing.method=newline_delimited`

## 3. 常用使用方法

### 3.1 查看采集是否正常

```bash
kubectl -n monitoring get pods -l app.kubernetes.io/instance=vector
kubectl -n monitoring logs ds/vector --tail=50
```

启动正常时可以看到：

```
Vector has started. version="0.61.0"
```

没有 sink 报错、VL 查询有数据即可。

### 3.2 修改采集范围

- 容器：`[sources.k8s]` 增加 `exclude_paths`，或在 transform 里按 `kubernetes.pod_namespace` 过滤
- 节点文件：修改 `[sources.node].include`
- journal：修改 `[sources.journal].include_units`

修改 `values-vector.yaml` 后重新执行 `install.sh`（`helm upgrade`）。chart 配置了 `rollWorkload: true`，会自动滚动 DaemonSet，不需要手动 restart。

### 3.3 按应用解析（Java 多行）

Vector 的多行在 source 层配置。为 Java 单独建一个 `file` source，避免影响其他容器：

```toml
[sources.java]
type = "file"
include = ["/var/log/pods/*_java-*_*/*.log"]
read_from = "end"
multiline.mode = "halt_with"
multiline.start_pattern = '^\d{4}-\d{2}-\d{2}'
multiline.condition_pattern = '^\s+|^Caused by:|^\s+\.\.\.'
multiline.timeout_ms = 1000
```

然后在 remap 中补 `log_source = "container"`，用独立 sink 写到 VL（stream 字段可按需指定）。

> 注意：`kubernetes_logs` source 已经覆盖所有容器，若再用 `file` 采 Java 会重复。
> 正确做法二选一：给 `kubernetes_logs` 配 `exclude_paths` 排除 Java Pod 目录，或不用 `kubernetes_logs`、全部改用 `file` + VRL 解析路径。

### 3.4 按应用解析（Go JSON）

在 remap 中解析：

```toml
[transforms.parse_json]
type = "remap"
inputs = ["k8s"]
source = '''
  parsed, err = parse_json(.message)
  if err == null {
    . = merge(., parsed)
    .log_source = "container"
  }
'''
```

保留原始消息时不要覆盖 `.message`，可把解析结果合并到其他字段。

### 3.5 选择性采集 / 不采集

- 按命名空间：

```toml
[transforms.filter_ns]
type = "filter"
inputs = ["k8s"]
condition = '.kubernetes.pod_namespace != "kube-system"'
```

- 按 Pod 标签：`condition = '!exists(.kubernetes.pod_labels.logging_off)'`
- 按容器名：`condition = '.kubernetes.container_name != "istio-proxy"'`
- 路由到不同输出：用 `route` transform，再分别接 sink（可写不同 VL tenant）

### 3.6 控制 stream 字段

stream 字段写在 sink 的 URI 上：

```
.../insert/jsonline?_stream_fields=kubernetes.pod_namespace,kubernetes.pod_labels.app,kubernetes.container_name
```

- 容器：建议 `pod_namespace + app label + container_name`，避免 `pod_name` 带来的高基数
- 节点文件：`file` 足够
- journal：`unit` 足够
- 不要放 `pod_ip`、`pod_id`、`container_id` 这类高基数且不稳定的字段

### 3.7 多目的地

```toml
[sinks.vlogs_archive]
type = "http"
inputs = ["k8s"]
uri = "http://other-vl:9428/insert/jsonline"
...
```

需要多 VL 复制/断网缓冲时，把 sink 指向 vlagent（Deployment，端口 9429），由 vlagent 统一复制。

## 4. 最佳实践

1. **一个节点一个采集器**：Vector 与 Fluent Bit / vlagent k8sCollector 不重复采同一文件。
2. **多行只在 source 配置**，不要试图在 sink 阶段合并。
3. **remap 只做必要加工**：Vector 的 VRL 很强，但每条日志都执行，复杂正则要注意性能。
4. **sink 开启 gzip**，减少跨节点/跨集群带宽。
5. **保留 `data_dir`**：放 hostPath，Pod 重启不丢 checkpoint；否则会重复发送。
6. **修改 values 后走 `helm upgrade`**（chart 自动滚动 Pod），并检查启动日志。
7. **字段命名统一**：Vector 用 `kubernetes.pod_namespace`，Fluent Bit 用 `kubernetes.namespace_name`，跨采集器查询要适配。

## 5. 踩坑指南

### 坑 1：启动报 `No sources defined in the config`

镜像默认读取 `/etc/vector/vector.yaml`。如果配置挂载为 `vector.toml`，必须显式指定：

```yaml
args:
  - --config
  - /etc/vector/vector.toml
```

### 坑 2：改了 values 但没生效

执行 `bash install.sh` 重新 `helm upgrade`；chart 会通过 checksum 注解自动滚动 Pod。

### 坑 3：VL 没有数据，但 Vector 没报错

按顺序检查：

1. `kubectl exec ds/vector -- ls /var/log/pods` 是否有文件
2. sink 的 URI、Service 名称、命名空间是否正确
3. VL 侧指标：`vl_http_errors_total{path="/insert/jsonline"}` 是否为 0
4. 首次启动默认回放历史日志，数据可能有延迟；确认 `read_from` 是否符合预期

### 坑 4：字段名对不上

Vector 输出 `message` / `timestamp` / `kubernetes.pod_namespace`；
Fluent Bit 输出 `log` / `time` / `kubernetes.namespace_name`。
URI 里的 `_msg_field` / `_time_field` 必须和实际字段一致，否则 `_msg` 或 `_time` 为空。

### 坑 5：镜像拉取卡住

`timberio/vector` 镜像不在节点本地时会现拉。长时间 `ContainerCreating` 按环境约定停机排查，不要反复重试。

### 坑 6：journald 无数据

- 节点必须存在 `/run/log/journal`（已 hostPath 挂载）
- 容器需要读 journal 的权限（本环境以 root 运行）
- `include_units` 的 unit 名不带 `.service`

## 6. 排障速查

```bash
# Pod / 事件
kubectl -n monitoring get pods -l app.kubernetes.io/instance=vector -o wide

# 运行日志
kubectl -n monitoring logs ds/vector --tail=100

# 进入容器检查挂载
kubectl -n monitoring exec ds/vector -- ls /var/log/pods | head

# VL 端到端
curl -k --resolve logs.demo.internal:443:192.168.5.250 \
  'https://logs.demo.internal/select/logsql/query?query=*&limit=3'
```
