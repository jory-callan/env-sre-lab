# Fluent Bit 使用示例

## 部署

```bash
# 一步部署
bash k8s/middleware/fluentbit/install.sh

# 确认运行
kubectl -n fluentbit get pods -o wide
NAME               READY   STATUS    RESTARTS   AGE   IP              NODE
fluent-bit-2k7n8   1/1     Running   0          10s   10.42.2.100     k3s-agent-1
fluent-bit-8m9zq   1/1     Running   0          10s   10.42.1.200     k3s-agent-2
fluent-bit-x3y5v   1/1     Running   0          10s   10.42.0.150     k3s-server-1
```

默认覆盖所有节点（含控制平面）。日志已自动写入 `vlsingle-monitoring:9428`。

## 验证日志写入

### 方式一：Grafana 查询

打开 `vm-grafana.demo.internal` → Explore → 数据源选 `VictoriaLogs` → 输入：

```
* | count()
```

返回日志总数即说明采集成功。

### 方式二：curl 验证

```bash
# 查询最近 5 分钟日志量
curl -s 'http://vm-logs.demo.internal/select/0/victorialogs/api/v1/query_range?query=count(*)&start=5m&step=1m'
```

### 方式三：查看 Fluent Bit 自身指标

```bash
kubectl -n fluentbit port-forward ds/fluent-bit 2020:2020
# 新终端
curl http://localhost:2020/api/v2/metrics
```

---

## 采集粒度控制（四种方式）

### 方式一：按 namespace 采集

只采集 `default` 和 `monitoring` 命名空间的日志。

编辑 `values.yaml`，取消 `filters` 中对应注释：

```yaml
config:
  filters: |
    [FILTER]
        Name        grep
        Match       kube.*
        Regex       $kubernetes['namespace_name'] ^(default|monitoring)$

    [FILTER]
        Name                kubernetes
        Match               kube.*
        Merge_Log           On
        Keep_Log            Off
        K8S-Logging.Parser  On
        K8S-Logging.Exclude On
```

重新部署：

```bash
bash k8s/middleware/fluentbit/install.sh
```

### 方式二：按日志级别过滤

只采集包含 `error` 或 `exception` 的日志行：

```yaml
    [FILTER]
        Name        grep
        Match       kube.*
        Regex       log ^.*(error|Error|ERROR|exception|Exception).*$
```

### 方式三：排除特定 Pod

排除所有 `debug-` 开头的 Pod：

```yaml
    [FILTER]
        Name        grep
        Match       kube.*
        Exclude     $kubernetes['pod_name'] ^debug-.*
```

### 方式四：Pod annotation 控制（推荐）

不需修改 Fluent Bit 配置，直接在目标 Pod 上加 annotation 即可控制日志采集。

**排除某个 Pod 的日志：**

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: my-app
spec:
  template:
    metadata:
      annotations:
        fluentbit.io/exclude: "true"    # 这个 Pod 不采集日志
    spec:
      containers:
        - name: app
          image: my-app:latest
```

**指定 Pod 使用自定义解析器：**

```yaml
annotations:
  fluentbit.io/parser: "java"    # 用 Java 多行解析器处理这个 Pod 的日志
```

**生效方式：** 添加 annotation 后，`kubectl apply` 重新创建 Pod 即可，Fluent Bit 自动感知，无需重启。

---

## 多行日志合并（Java 堆栈）

默认配置已启用 `cri`、`java`、`python` 三种多行解析器。部署后 Java 应用的 Exception 堆栈会自动合并为一条完整日志。

**验证：** 部署一个测试应用：

```bash
kubectl run test-java --image=busybox -- sh -c '
echo "2026-01-01 10:00:00 ERROR: NullPointerException"
echo "  at com.example.Service.process(Service.java:42)"
echo "  at com.example.Controller.handle(Controller.java:15)"
echo "  ... 3 more"
sleep 3600
'
```

在 Grafana 中查询：

```
"NullPointerException"
```

正常情况这 4 行会合并为一条日志条目。如果看到 4 条独立记录，说明多行解析未生效，检查 `values.yaml` 中 `multiline.parser` 配置。

---

## 切换采集节点

### 只采集控制平面节点

```yaml
tolerations: []
nodeSelector:
  node-role.kubernetes.io/control-plane: "true"
```

### 排除控制平面节点

```yaml
tolerations: []
nodeSelector:
  node-role.kubernetes.io/control-plane: "false"
```

---

## 从 VLAgent 切换到 Fluent Bit

Fluent Bit 可与现有 VLAgent 共存，验证通过后再切换。

```bash
# 1. 部署 Fluent Bit
bash k8s/middleware/fluentbit/install.sh

# 2. 验证日志已写入 VictoriaLogs
kubectl -n fluentbit get pods

# 3. 确认无误后，缩容 VLAgent
kubectl -n monitoring scale deployment vlagent-monitoring --replicas=0

# 4. 观察一段时间，确认日志采集正常
# 5. 如需回退，恢复 VLAgent 并卸载 Fluent Bit
kubectl -n monitoring scale deployment vlagent-monitoring --replicas=1
helm -n fluentbit uninstall fluent-bit
```

---

## 完整配置示例

以下是一个按 namespace 过滤 + 仅采集 error 日志 + 排除 debug Pod 的组合配置：

```yaml
config:
  inputs: |
    [INPUT]
        Name              tail
        Tag               kube.*
        Path              /var/log/containers/*.log
        multiline.parser  cri, java, python
        DB                /var/log/flb_kube.db
        Mem_Buf_Limit     50MB
        Skip_Long_Lines   On
        Refresh_Interval  10

  filters: |
    # Kubernetes 元数据（先注入，后续 grep 才能引用 $kubernetes['namespace_name']）
    [FILTER]
        Name                kubernetes
        Match               kube.*
        Merge_Log           On
        Keep_Log            Off
        K8S-Logging.Parser  On
        K8S-Logging.Exclude On
        Annotations         On
        Labels              On
        Buffer_Size         1MB

    # 只采集 default 和 monitoring 命名空间
    [FILTER]
        Name        grep
        Match       kube.*
        Regex       $kubernetes['namespace_name'] ^(default|monitoring)$

    # 只采集包含 error/exception 的日志
    [FILTER]
        Name        grep
        Match       kube.*
        Regex       log ^.*(error|Error|ERROR|exception|Exception).*$

    # 排除 debug- 开头的 Pod
    [FILTER]
        Name        grep
        Match       kube.*
        Exclude     $kubernetes['pod_name'] ^debug-.*

    # 将 kubernetes 嵌套字段提升到顶层（用于 _stream_fields）
    [FILTER]
        Name        nest
        Match       kube.*
        Operation   lift
        Nested_under kubernetes
        Add_prefix  kubernetes.

  outputs: |
    [OUTPUT]
        Name            http
        Match           *
        Host            vlsingle-monitoring.monitoring.svc.cluster.local
        Port            9428
        URI             /insert/jsonline?_stream_fields=kubernetes.namespace_name,kubernetes.container_name,kubernetes.pod_name&_msg_field=log&_time_field=date
        Format          json_lines
        Json_date_key   date
        Json_date_format iso8601
        Retry_Limit     2
        Retry_Delay     3
```

---

## 排查

| 问题 | 排查步骤 |
|------|---------|
| Pod 未启动 | `kubectl -n fluentbit describe pod <name>` 查看 Events |
| 日志未写入 | `kubectl -n fluentbit logs <pod-name>` 看 Fluent Bit 自身日志 |
| VictoriaLogs 无数据 | curl 验证 `vlsingle-monitoring:9428` 可达性 |
| annotation 不生效 | 确认 annotation 在 Pod template 上，且 Pod 已重建 |
