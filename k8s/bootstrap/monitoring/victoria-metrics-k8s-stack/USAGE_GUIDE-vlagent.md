# VLAgent 使用指南、配置与边界

VLAgent 是 VictoriaLogs 官方的日志采集/转发组件，由 VM Operator 通过 `VLAgent` CR 管理。
本文件说明在 `victoria-metrics-k8s-stack` 中如何配置它，以及它能做什么、不能做什么。

## 1. 定位

VLAgent 解决的是**采集 + 缓冲 + 复制**：

- 采集 K8s 容器日志（`k8sCollector`，DaemonSet 模式）
- 采集宿主机文件日志（`fileCollector`）
- 接收 syslog（`syslogSpec`，TCP/UDP）
- 接收所有 VL 支持的 HTTP 写入协议（jsonline、OTLP、ES bulk、Loki、native）
- 写入多个 VictoriaLogs，下游不可用时落盘排队

它**不是解析器**：不做 Java 多行合并、grok/正则文本解析、复杂字段改写。
需要这些能力时，让 Fluent Bit / Vector 在前，VLAgent 在后做聚合与复制。

## 2. 与 Fluent Bit 的关系

VLAgent 的 `k8sCollector` 本身就是 DaemonSet，会读取同一批 `/var/log/pods`。
**同一节点上不要同时启用 VLAgent k8sCollector 和 Fluent Bit 的容器采集**，否则 VL 会出现双份日志。

三种常见拓扑：

```
1) Fluent Bit / Vector DaemonSet ──> VLSingle                 （简单直投）

2) Fluent Bit / Vector DaemonSet ──> VLAgent(Deployment) ──> 多个 VL
                                        （缓冲/复制/HA）

3) VLAgent k8sCollector DaemonSet ──> VLSingle                （全 VL 原生，无多行解析）
```

## 3. 启用方式（chart values）

在 `values-vmstack.yaml` 中：

```yaml
vlagent:
  enabled: true
  spec:
    image:
      repository: victoriametrics/vlagent
      tag: v1.53.0

    remoteWrite:
      - url: http://vlsingle-monitoring.monitoring.svc.cluster.local:9428/insert/native

    remoteWriteSettings:
      tmpDataPath: /var/lib/vlagent-data
      maxDiskUsagePerURL: 2GiB

    k8sCollector:
      enabled: true

    resources:
      requests:
        cpu: 20m
        memory: 128Mi
```

`spec` 直接透传 `VLAgent` CRD；完整字段见 [Operator API](https://docs.victoriametrics.com/operator/api/#v1-vlagent)。

## 4. 关键配置项

### 4.1 stream 字段

默认 stream：

```
kubernetes.container_name, kubernetes.pod_name, kubernetes.pod_namespace
```

修改：

```yaml
extraArgs:
  kubernetesCollector.streamFields: "kubernetes.pod_namespace,kubernetes.pod_labels.app,kubernetes.container_name"
```

可用字段：`container_name`、`pod_name`、`pod_namespace`、`pod_ip`、`container_id`，以及
`pod_labels.*`、`pod_annotations.*`、`node_labels.*`、`node_annotations.*`、
`namespace_labels.*`、`namespace_annotations.*`。

注意：

- Pod 标签默认随日志带上（`includePodLabels=true`），注解默认不带（`includePodAnnotations=false`）
- 不要放 `pod_ip`、`pod_id` 等高基数且不稳定的字段
- 去掉 `pod_name` 可以降低 stream 基数，但会失去按单 Pod 的 stream 裁剪

### 4.2 自定义字段与忽略字段

```yaml
extraArgs:
  kubernetesCollector.extraFields: '{"env":"demo","team":"sre"}'
  kubernetesCollector.ignoreFields: "kubernetes.pod_id"
```

`extraFields` 加的字段也可以写进 `streamFields`。

### 4.3 过滤：采哪些、不采哪些

```yaml
extraArgs:
  kubernetesCollector.excludeFilter: 'kubernetes.pod_namespace:in(kube-system,logging) or kubernetes.pod_labels.logging:="off"'
```

- 语法是 LogsQL filter，不支持 pipe
- 过滤在读文件之前生效，能省 CPU/IO
- 排除自身日志：

```yaml
extraArgs:
  envflag.enable: "true"
  kubernetesCollector.excludeFilter: 'kubernetes.pod_name:=%{HOSTNAME}'
```

### 4.4 msg / time 字段

```yaml
extraArgs:
  kubernetesCollector.msgField: "message,msg,log"
  kubernetesCollector.timeField: "time,timestamp,ts"
```

VLAgent 会自动解析 JSON 日志并按上述顺序取第一个命中的字段。找不到时间字段时使用容器运行时时间。

### 4.5 宿主机文件日志（fileCollector）

```yaml
spec:
  extraArgs:
    fileCollector.glob: "/host-logs/nginx/*.log,/host-logs/app/*.log"
  volumes:
    - name: host-logs
      hostPath:
        path: /var/log
  volumeMounts:
    - name: host-logs
      mountPath: /host-logs
      readOnly: true
```

- 默认 stream 是 `hostname + file`
- 适合 nginx、Redis、ClickHouse 等写文件的场景
- 多行、复杂解析不支持；需要时在前置采集器处理

### 4.6 syslog

```yaml
spec:
  syslogSpec:
    tcpListeners:
      - listenPort: 8094
        tenantID: "0:0"
    udpListeners:
      - listenPort: 8095
        tenantID: "0:0"
```

可接 rsyslog / syslog-ng / 网络设备；TCP 支持 TLS，UDP 不支持。

### 4.7 持久化缓冲

默认使用 ephemeral，Pod 删除会丢缓冲。生产建议：

```yaml
spec:
  storage:
    volumeClaimTemplate:
      spec:
        resources:
          requests:
            storage: 10Gi
```

或使用 hostPath + `remoteWriteSettings.tmpDataPath`。

### 4.8 多目的地复制

```yaml
spec:
  remoteWrite:
    - url: http://vlsingle-primary.monitoring.svc:9428/insert/native
    - url: http://vlsingle-dr.other.svc:9428/insert/native
```

任一目标不可用时，VLAgent 会在磁盘排队，恢复后补发。

## 5. 能做什么、不能做什么

| 能力 | 支持 | 说明 |
|------|------|------|
| K8s 容器日志 | ✅ | containerd / docker 均可，自动补元数据 |
| 宿主机文件日志 | ✅ | `fileCollector.glob` + hostPath |
| syslog | ✅ | TCP/UDP |
| 独立 Docker 日志 | ⚠️ | 无专用输入；可 fileCollector 采 `*-json.log` |
| JSON 字段提取 | ✅ | 自动识别 `message/msg/log`、`time/timestamp/ts` |
| Java 多行合并 | ❌ | 无多行解析能力，stack trace 会拆条 |
| grok / 正则解析 | ❌ | 交给 Fluent Bit / Vector |
| 磁盘缓冲、多 VL 复制 | ✅ | 核心优势 |
| 按应用选 parser | ❌ | 只能整体采或不采 |

## 6. 验证与排障

```bash
# CR 与 DaemonSet
kubectl -n monitoring get vlagent
kubectl -n monitoring get ds,pods -l app.kubernetes.io/name=vlagent

# 运行日志
kubectl -n monitoring logs ds/vlagent-monitoring --tail=50

# VL 查询（现有 VL）
curl -k --resolve logs.demo.internal:443:192.168.5.250 \
  'https://logs.demo.internal/select/logsql/query?query=*&limit=5'
```

常见问题：

1. **Pod 起不来 / 镜像拉取卡住**：`victoriametrics/vlagent` 镜像不在节点本地，网络异常时会长时间 `ContainerCreating`。
2. **没有日志**：确认没有同时跑 Fluent Bit 采同一批文件；确认 `excludeFilter` 没把目标排除；确认 `remoteWrite.url` 可达。
3. **字段名和 Fluent Bit 不一致**：VLAgent 用 `kubernetes.pod_namespace`，Fluent Bit 用 `kubernetes.namespace_name`。
4. **多行断裂**：VLAgent 不支持多行，改用 Fluent Bit / Vector 前置。
5. **需要删除**：`vlagent.enabled: false` 后 `helm upgrade`；Operator 创建的集群级 RBAC 按实际生成的名称清理。

## 7. 命名约定

- 采集器资源统一 `logs-` 前缀：`logs-vlagent`、`logs-fluent-bit`、`logs-vector`
- 临时测试环境统一 `test-` 前缀：`test-vlogs-vlagent`，测完删除命名空间
- 生产/长期组件放 `monitoring` 命名空间，不单独新建日志命名空间

## 8. 推荐结论

- 只采 K8s 容器日志、不需要多行/复杂解析 → VLAgent k8sCollector 最简
- 需要 Java 多行、JSON 深度解析、按应用路由 → Fluent Bit / Vector 前置
- 需要多 VL 复制、断网缓冲、跨集群汇聚 → VLAgent 作为 Deployment 聚合层
- 不要让 VLAgent k8sCollector 和 Fluent Bit 同时采同一批容器日志
