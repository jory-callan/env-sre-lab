# Fluent Bit — 日志采集器

## 概述

Fluent Bit 是一个 CNCF 毕业项目，C 语言编写，专为 Kubernetes 环境设计的轻量级日志采集器。
相比当前使用的 VLAgent，Fluent Bit 的优势在于：

| 能力 | VLAgent | Fluent Bit |
|------|---------|------------|
| 采集时过滤 | ❌ 不支持 | ✅ grep filter，按 namespace/级别/Pod 过滤 |
| 多行合并 | ❌ 不支持 | ✅ 内置 cri/java/python 解析器 |
| 资源占用 | ~15MB | ~5MB |
| Pod annotation 控制 | ❌ | ✅ `fluentbit.io/exclude: "true"` |
| 自定义输出 | 仅 VictoriaLogs | VictoriaLogs/Loki/ES 等多写 |

## 架构

```
节点日志 → Fluent Bit (DaemonSet) → HTTP → VictoriaLogs (vlsingle)
                                              ↓
                                          Grafana (VictoriaLogs datasource)
```

## 部署

```bash
bash k8s/middleware/fluentbit/install.sh
```

## 配置说明

### 采集粒度控制

Fluent Bit 支持多种采集粒度控制方式，按需求选择：

**1. 按 namespace 过滤（在 values.yaml 中取消注释）**

```yaml
config:
  filters: |
    [FILTER]
        Name        grep
        Match       kube.*
        Regex       $kubernetes['namespace_name'] ^(default|monitoring)$
```

**2. 按日志级别过滤**

```yaml
    [FILTER]
        Name        grep
        Match       kube.*
        Regex       log ^.*(error|Error|ERROR|exception|Exception).*$
```

**3. 排除特定 Pod**

```yaml
    [FILTER]
        Name        grep
        Match       kube.*
        Exclude     $kubernetes['pod_name'] ^debug-pod-.*
```

**4. Pod annotation 控制（无需修改配置）**

在 Pod 上添加 annotation 即可排除该 Pod 的日志：

```yaml
annotations:
  fluentbit.io/exclude: "true"
```

### 结构化日志解析

Fluent Bit 支持按应用提取结构化字段。当前已配置 ingress-nginx 解析器，自动从访问日志中提取 `status`、`method`、`path`、`request_time`、`ssl_protocol` 等 20+ 字段。

在 VictoriaLogs 中可直接用字段过滤查询：

```logs
# 查询特定状态码
{kubernetes.namespace_name="ingress-nginx", status="500"}

# 按请求耗时排序
{kubernetes.namespace_name="ingress-nginx"} | sort by (request_time) desc

# 按 SSL 协议统计
{kubernetes.namespace_name="ingress-nginx"} | stats by (ssl_protocol) count()
```

如需为其他应用添加结构化解析，在 `customParsers` 中追加 parser 定义，并在 `filters` 中插入 `parser` filter：

```yaml
config:
  customParsers: |
    [PARSER]
        Name        my-app
        Format      regex
        Regex       ^(?<field1>...) (?<field2>...) ...
        Types       field1:integer field2:float

  filters: |
    # 先 grep 筛选目标应用（按 namespace）
    [FILTER]
        Name        grep
        Match       kube.*
        Regex       $kubernetes['namespace_name'] ^my-app$

    # 再 parser 结构化解析
    [FILTER]
        Name        parser
        Match       kube.*
        Key_Name    log
        Parser      my-app
        Reserve_Data On
        Preserve_Key On
```

`Reserve_Data On` 确保解析失败时保留原始日志，不丢数据。

### 多行日志合并

默认支持 `cri`（K3s 容器运行时）、`java`（Java 堆栈追踪）、`python` 三种多行解析器。
这意味着 Java 应用的 Exception 堆栈会作为一条完整日志记录，而不是被拆成几十行。

### 节点覆盖

默认在所有节点（含控制平面）上运行。如需只采集控制平面日志：

```yaml
tolerations: []
nodeSelector:
  node-role.kubernetes.io/control-plane: "true"
```

## 验证

部署后检查 Pod 状态：

```bash
kubectl -n fluentbit get pods
```

验证日志写入 VictoriaLogs：

```bash
# 查询日志总数
curl -s 'http://vm-logs.demo.internal/select/0/victorialogs/api/v1/query_range?query=count(*)'
```

或在 Grafana 中打开 VictoriaLogs datasource，执行：

```logs
* | count()
```

## 与现有 VLAgent 的关系

Fluent Bit 是 VLAgent 的替代方案，两者可共存。部署后 VictoriaLogs 会同时接收两路日志。
如需切换，在 Fluent Bit 验证通过后，将 VLAgent 的 replicas 降为 0 即可。

## 文件

| 文件 | 说明 |
|------|------|
| `helm-chart-fluent-bit-0.57.9.tgz` | Helm chart (Fluent Bit 5.0.9) |
| `values.yaml` | 配置 - 采集规则 + VictoriaLogs 输出 |
| `install.sh` | 安装脚本 |
| `example.md` | 使用示例（采集粒度控制、多行合并、结构化解析） |
| `README.md` | 本文件 |
