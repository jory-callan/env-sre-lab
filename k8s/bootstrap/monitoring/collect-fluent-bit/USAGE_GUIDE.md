# Fluent Bit 使用指南、最佳实践与踩坑手册

本文面向在本仓库环境中实际维护 Fluent Bit 的人，重点说明“怎么改、怎么验证、哪些坑不要踩”。基础安装信息见 [README.md](README.md)。

## 1. 角色与链路

当前部署形态：

```
容器 stdout/stderr  /var/log/containers/*.log                 ─┐
节点文件日志        /var/log/{syslog,kern.log,auth.log,dmesg}  ─┤
systemd journal     关键 unit（k3s/containerd/ssh/...）        ─┘
        │  tail / systemd input + kubernetes filter + modify
        ▼
Fluent Bit DaemonSet（monitoring/collect-fluent-bit）
        │  OTLP/HTTP  /v1/logs
        ▼
OTel Collector（monitoring/otel-collector:4318）
        │  OTLP/HTTP
        ▼
VictoriaLogs（vlsingle-monitoring:9428/insert/opentelemetry/v1/logs）
```

Fluent Bit 只负责“采集 + 附加 Kubernetes 元数据 + 本地缓冲 + 发送”，不做存储和长期归档。真正的落库由 OTel Collector 与 VictoriaLogs 完成；OTel 保持 chart 默认（`k8sattributes` 预设对所有 pipeline 生效，不做来源特判）。

## 2. 配置模型

`values-fluent-bit.yaml` 里的 `config` 对应 Fluent Bit 的经典配置文件：

| 配置块 | 作用 |
|--------|------|
| `config.service` | 全局参数：Flush、Log_Level、HTTP_Server、Health_Check，以及 `Storage.Path` 等文件系统缓冲参数 |
| `config.inputs` | 输入：容器 tail（`kube.*`）、节点文件 tail（`node.*`）、systemd journal（`host.*`），每个输入独立 DB |
| `config.filters` | 过滤器：`kubernetes` + 两条 `modify`（标记 `log_source`、systemd 字段改名） |
| `config.outputs` | 输出：`opentelemetry`，带 gzip、无限重试和 2G 磁盘队列上限 |
| `config.customParsers` | 自定义 parser（默认未覆盖） |

修改后执行：

```bash
cd k8s/bootstrap/monitoring/collect-fluent-bit
bash install.sh
kubectl -n monitoring rollout status ds/fluent-bit
```

`install.sh` 使用 `helm upgrade --install`，配置变化会触发 ConfigMap checksum 变化并滚动重启 DaemonSet。

## 3. 常用使用方法

### 3.1 查看采集是否正常

```bash
# Pod 是否全部 Ready（每个节点一个）
kubectl -n monitoring get pods -l app.kubernetes.io/instance=fluent-bit -o wide

# 最近输出状态，正常应持续出现 HTTP status=200
kubectl -n monitoring logs ds/fluent-bit --tail=30

# 采集指标
kubectl -n monitoring port-forward svc/fluent-bit 2020:2020
curl -s localhost:2020/api/v2/metrics/prometheus | grep -E "fluentbit_(input|output)"
```

关键指标：

| 指标 | 含义 |
|------|------|
| `fluentbit_input_records_total` | 读入的日志条数 |
| `fluentbit_output_proc_records_total` | 成功发送的条数 |
| `fluentbit_output_errors_total` | 发送失败次数 |
| `fluentbit_output_retries_total` | 重试次数 |

### 3.2 在 Grafana / VictoriaLogs 中查询

```logsql
# 按来源区分
log_source:"container"
log_source:"node"
log_source:"systemd"

# 某个命名空间
kubernetes.namespace_name:"monitoring"

# 某个 Pod
kubernetes.pod_name:"kite-xxx"

# 关键字
"timeout" AND kubernetes.namespace_name:"app-kite"

# 排除自身采集日志，避免递归噪音
kubernetes.namespace_name:"monitoring" AND kubernetes.container_name:!"fluent-bit"
```

OTLP 进入 VictoriaLogs 后，日志正文在 `_msg`，Kubernetes 元数据以 `kubernetes.*` 普通属性保留，VictoriaLogs 也可能把它们选为 stream 字段。节点日志还带有 `log_file`（`Path_Key`）。

### 3.3 增加新的采集路径

例如采集节点上的 `/var/log/myapp/*.log`：

```yaml
config:
  inputs: |
    [INPUT]
        Name tail
        Path /var/log/myapp/*.log
        Tag myapp.*
        DB /var/lib/fluent-bit/data/myapp.db
        DB.Sync normal
        Storage.Type filesystem
        Mem_Buf_Limit 5MB
        Skip_Long_Lines On
        Read_from_Head Off

  filters: |
    [FILTER]
        Name modify
        Match myapp.*
        Add log_source node

  outputs: |
    [OUTPUT]
        Name opentelemetry
        Match *
        Host otel-collector.monitoring.svc.cluster.local
        Port 4318
        Logs_uri /v1/logs
        Logs_Body_Key $log
        Logs_Body_Key_Attributes On
        Compress gzip
        Tls Off
        Retry_Limit False
        Storage.Total_Limit_Size 2G
```

- 新输入要补 `DB`（放在 `/var/lib/fluent-bit/data` 下）与 `Storage.Type filesystem`，否则重启后会从头/尾重读。
- 输出 `Match *` 已覆盖全部来源，一般不需要为每个新 Tag 复制一份 output。
- 新路径需要额外的 hostPath 挂载（`extraVolumes` / `extraVolumeMounts`），chart 默认只挂 `/var/log` 和 `/var/lib/docker/containers`；当前 values 额外挂了 `/var/lib/fluent-bit` 和 `/run/log/journal`。

### 3.4 丢弃不需要的日志

优先在 Fluent Bit 侧丢弃，减少 OTel 和 VictoriaLogs 的压力：

```yaml
filters: |
  [FILTER]
      Name kubernetes
      Match kube.*
      Merge_Log On
      Keep_Log On
      K8S-Logging.Parser On
      K8S-Logging.Exclude On

  # 丢弃 healthz / readiness 之类的噪音
  [FILTER]
      Name grep
      Match kube.*
      Exclude log (healthz|readiness|livez)
```

更好的做法是通过 Pod annotation 让 kubernetes filter 自动排除：

```yaml
metadata:
  annotations:
    fluentbit.io/exclude: "true"
```

需要 `K8S-Logging.Exclude On`（当前已开启）。

### 3.5 解析 JSON 日志并保留原始消息

当前配置：

```yaml
[FILTER]
    Name kubernetes
    Match kube.*
    Merge_Log On
    Keep_Log On
```

- `Merge_Log On`：把 JSON 日志展开成字段，便于按 `level`、`trace_id` 等查询。
- `Keep_Log On`：保留原始 `log` 字段，供 `Logs_Body_Key $log` 使用。

如果不需要结构化字段，可以关掉 `Merge_Log`，减少 CPU 和字段数量。

### 3.6 添加静态字段

```yaml
[FILTER]
    Name modify
    Match kube.*
    Add cluster demo-cluster
    Add env lab
```

字段会作为 OTLP attributes 进入 VictoriaLogs，可直接 `env:"lab"` 查询。

### 3.7 写入 VictoriaLogs：优先原生 jsonline

Fluent Bit 写 VL 有两条可用路径：

**A. 原生 JSON stream API（推荐）**

```ini
[OUTPUT]
    Name http
    Match kube.*
    Host vlsingle-monitoring.monitoring.svc.cluster.local
    Port 9428
    URI /insert/jsonline?_stream_fields=kubernetes.pod_name,kubernetes.namespace_name,kubernetes.container_name&_msg_field=log&_time_field=time
    Format json_lines
    Json_Date_Key time
    Json_Date_Format iso8601
    Compress gzip
    Retry_Limit 3
```

优点：`_stream` 完全可控、只有一份 `_time`、没有 OTLP 信封字段。

**B. OTLP 输出（当前生产链路，经 OTel Collector）**

```ini
[OUTPUT]
    Name opentelemetry
    Match *
    Host otel-collector.monitoring.svc.cluster.local
    Port 4318
    Logs_uri /v1/logs
    Logs_Body_Key $log
    Logs_Body_Key_Attributes On
    Compress gzip
```

适用：需要 OTel 做多目的地、脱敏、采样、enrichment。注意 Fluent Bit 的 OTel 输出无法设置 VL stream 字段，落库后 `_stream={}`，且会多出 `scope.*`、`severity_*` 和重复 `time` 字段。

**选择原则**：只写 VL 时用 A；需要 OTel 加工/分发时用 B，并在 OTel 侧修复 stream 和冗余字段。

### 3.8 Java 应用：多行日志

多行解析必须在 INPUT 层，按容器名匹配单独建一个 tail：

```ini
[INPUT]
    Name tail
    Path /var/log/containers/*_java-*_*.log
    multiline.parser java
    Tag java.*
    DB /var/lib/fluent-bit/data/java.db
    Read_from_Head Off

[FILTER]
    Name kubernetes
    Match java.*
    Merge_Log On
    Keep_Log On
```

内置 `java` parser 能合并 `at ...`、`Caused by:`、`... N more`。自定义格式用 `[MULTILINE_PARSER]` 写正则，并在 tail 中引用：

```ini
[MULTILINE_PARSER]
    Name java_custom
    Type regex
    Key_Name log
    Flush_Timeout 1000
    Rule "start_state" "/^\d{4}-\d{2}-\d{2}/" "cont"
    Rule "cont" "/^\s+/" "cont"
```

注意：如果同一 Pod 同时被 `kube.*` 和 `java.*` 两个 input 匹配，会重复采集；用 `Path` 精确区分，或在 `kube.*` 输入里 `Exclude` 掉 Java 路径。

### 3.9 Go 应用：直接解析 JSON

```ini
[FILTER]
    Name parser
    Match kube.*
    Key_Name log
    Parser json
    Reserve_Data On
```

或者用 kubernetes filter 自动解析，同时保留原始消息：

```ini
[FILTER]
    Name kubernetes
    Match kube.*
    Merge_Log On
    Merge_Log_Key log_processed
    Keep_Log On
```

`Merge_Log_Key` 很重要：不设置时解析结果可能覆盖 `log`，导致 jsonline 的 `_msg_field=log` 取不到原文。

### 3.10 单独采集 / 不采集

- **Pod 级排除**：Pod 加 annotation `fluentbit.io/exclude: "true"`，并保持 `K8S-Logging.Exclude On`
- **Pod 级指定 parser**：annotation `fluentbit.io/parser: json`
- **命名空间/标签过滤**：

```ini
[FILTER]
    Name grep
    Match kube.*
    Exclude kubernetes.namespace_name ^kube-system$
```

- **按应用分流**：`rewrite_tag` 改 tag，再用不同 `[OUTPUT]` 写到不同 VL tenant（`header AccountID/ProjectID`）或不同 stream 字段
- **文件级排除**：tail 的 `Exclude_Path` 排除特定容器日志

## 4. 最佳实践

### 4.1 资源与调度

- 当前 CPU request 为 `20m`，这是为了让单节点 lab 能调度；生产环境应根据日志量提高，例如 `100m~500m`。
- **必须显式写 `requests.cpu`**：Kubernetes 会把未声明的 request 默认成 limit，导致实际申请 `200m`，在 requests 已满的节点上直接 Pending。
- `tolerations: [{operator: Exists}]` 保证控制面节点也能采集；如果只想采工作节点，应改为精确容忍。
- `Mem_Buf_Limit 5MB` 是每输入的内存上限，日志突增时会暂停读取而不是无限吃内存。

### 4.2 时间与字段

- `Read_from_Head Off`（容器/节点 tail）和 `Read_From_Tail On`（systemd）表示从尾部开始读，避免重复采集历史日志。
- 每个输入都配置了独立的 `DB`，统一放在 hostPath `/var/lib/fluent-bit/data`：
  - 容器 `kube.db`
  - 节点 `node-syslog.db` / `node-kernel.db` / `node-auth.db` / `node-dmesg.db`
  - systemd `systemd.db`
- `Storage.Type filesystem` + `service.Storage.Path /var/lib/fluent-bit/data`：输入和输出队列都落盘，Fluent Bit 重启或后端抖动时不会丢位置和待发送数据。
- `Logs_Body_Key $log` 只取原始行作为正文；结构化字段仍会作为 attributes 保留。不要把 `Keep_Log` 关掉，否则 `$log` 不存在，正文会变空。

### 4.3 输出与重试

- `Retry_Limit False` 表示无限重试；配合 `Storage.Total_Limit_Size 2G`，下游长时间不可用时会按磁盘容量回压，而不是直接丢弃。
- `Compress gzip` 降低 OTLP 传输体积。
- 只保留一个主要输出，避免同时写 VictoriaLogs 和 Promtail/Loki 造成重复日志与双倍资源消耗。
- 输出目标优先用集群内 Service DNS，不经过 Gateway；Gateway 只给集群外客户端使用。

### 4.4 元数据与基数

- `kubernetes` filter 会增加 Pod、Namespace、Container、Label 等字段，统一以 `kubernetes.*` 属性保留。VictoriaLogs 会把部分字段作为 stream 字段，字段基数过高会影响索引效率。
- 三类日志通过 `log_source=container|node|systemd` 区分，查询时优先带上这个条件。
- Fluent Bit 5.1 的 OTel output 无法为每条记录动态生成 pod 级 OTLP Resource，因此日志的 Resource 为空，不要期待后端出现 `k8s.pod.*` Resource 属性；Pod 信息看 `kubernetes.pod_name` 等日志属性。
- 不要无脑开启 `Merge_Log` + 所有 label；如果日志里带 `request_id`、`trace_id` 等高基数字段，把它们保留为普通字段即可，不要配置成 stream 字段。
- `K8S-Logging.Parser On` 和 `K8S-Logging.Exclude On` 依赖 RBAC 读取 Pod 信息；chart 默认已创建 ClusterRole。

### 4.5 变更管理

1. 修改 `values-fluent-bit.yaml`。
2. 在测试命名空间或单节点验证配置（Fluent Bit 配置错误通常表现为 CrashLoopBackOff 或输出 4xx）。
3. `bash install.sh`。
4. 观察 `kubectl logs ds/fluent-bit` 是否持续 200。
5. 在 Grafana 查 `kubernetes.namespace_name:"monitoring"` 确认新日志进入。

## 5. 踩坑指南

### 坑 1：CPU request 没写，Pod 一直 Pending

Kubernetes 对 Container 的默认规则是：**声明了 limit 但没声明 request 时，request 自动等于 limit**。

如果 values 只写：

```yaml
resources:
  limits:
    cpu: 200m
```

实际 Pod 会申请 `cpu: 200m`。在 `requests` 已满的节点上会报：

```
0/1 nodes are available: 1 Insufficient cpu
```

正确写法：

```yaml
resources:
  requests:
    cpu: 20m
    memory: 64Mi
  limits:
    cpu: 200m
    memory: 256Mi
```

### 坑 2：`_msg` 为空

原因通常是 `Keep_Log Off` + `Merge_Log On`：原始 `log` 字段被合并后删除，而输出仍然配置 `Logs_Body_Key $log`。

修复：保持 `Keep_Log On`，或改为指向实际存在的字段。

### 坑 3：日志重复

常见原因：

- 同时部署了 Promtail / vlagent / 本 Fluent Bit，多个采集器写同一后端。
- `Read_from_Head On` 且没有 tail DB，重启后重新读取。
- 下游超时但实际已写入，Fluent Bit 重试导致 at-least-once 重复。

处理：只保留一个采集器；需要严格去重时在查询侧按 `_time` + `log` 去重，或引入日志指纹字段。

### 坑 4：镜像拉取卡住

- chart 默认镜像仓库是 `cr.fluentbit.io`，内网 mirror 未覆盖，必须改为 `docker.io/fluent/fluent-bit`。
- 如果 Pod 长时间 `ContainerCreating` 且事件一直 `Pulling`，先检查节点到 registry mirror 的连通性和速度；这是机器网络问题，不是配置问题。
- 可先用 `crictl pull docker.io/fluent/fluent-bit:5.1.3` 预热镜像，再部署。

### 坑 5：多行日志被拆成多条

Java 堆栈、Python traceback 等需要 `multiline.parser`。当前使用 `docker, cri`，只处理 Docker/CRI 标准的多行标记。应用自定义格式需要在 `customParsers` 中定义 `multiline` parser，并替换 `multiline.parser`。

### 坑 6：ServiceMonitor 创建失败

只有集群缺少 `monitoring.coreos.com/v1` CRD 时，开启 `serviceMonitor.enabled` 才会导致 Helm 安装失败：

```
no matches for kind "ServiceMonitor" in version "monitoring.coreos.com/v1"
```

当前 VM Stack 的 `install.sh` 已先安装 Prometheus Operator CRD，`serviceMonitor.enabled: true`（30s）可以正常工作，并由 VM Operator 转换成 `VMServiceScrape` 供 VMAgent 采集。

### 坑 7：日志没有 pod 级 Resource 属性

Fluent Bit 5.1 的 OTel output 只能生成固定的 Resource，无法按记录动态写入 `k8s.pod.*`。当前约定是 Resource 留空，Pod 信息全部放在日志属性 `kubernetes.*` 中。  
查询时用 `kubernetes.pod_name` / `kubernetes.namespace_name`，不要用 `resource.attributes["k8s.pod.name"]`；也不要在 OTel logs pipeline 里加 `k8sattributes` 试图补齐，Fluent Bit 日志走 Service DNS 且不带 `k8s.pod.ip`，补不到正确结果。

### 坑 8：systemd 没有数据

systemd 输入依赖节点 journal 目录。values 已挂载：

- `/var/log/journal`（journal 持久化目录）
- `/run/log/journal`（运行时 journal）

如果节点未启用持久化 journal，`/var/log/journal` 可能为空，此时只能采到 `/run/log/journal` 中尚未轮转的内容。另外 Tag 为 `host.*` 的日志必须匹配 `_SYSTEMD_UNIT` 过滤列表，不在列表中的 unit 不会被采集。

## 6. 排障速查

```bash
# 1. Pod 状态与事件
kubectl -n monitoring describe ds/fluent-bit
kubectl -n monitoring get events --sort-by=.lastTimestamp | tail -30

# 2. 配置是否生效
kubectl -n monitoring get cm fluent-bit -o yaml

# 3. 运行日志
kubectl -n monitoring logs ds/fluent-bit --tail=100

# 4. 采集指标
kubectl -n monitoring port-forward svc/fluent-bit 2020:2020
curl -s localhost:2020/api/v2/metrics/prometheus | grep -E "errors|retries|proc_records"

# 5. ServiceMonitor 转换与采集目标
kubectl -n monitoring get vmservicescrape | grep fluent-bit
kubectl -n monitoring port-forward svc/vmagent-monitoring 8429:8429
curl -s localhost:8429/targets | grep fluent-bit

# 6. 端到端验证
kubectl -n monitoring run log-test --rm -it --image=busybox:1.38.0 --restart=Never -- sh -c 'echo fluent-bit-e2e-test'
# 然后在 Grafana / VictoriaLogs 查询 fluent-bit-e2e-test，并带上 log_source:"container"
```
