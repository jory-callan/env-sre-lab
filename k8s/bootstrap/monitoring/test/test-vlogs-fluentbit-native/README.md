# test-vlogs-fluentbit-native（链路 D：Fluent Bit native HTTP/jsonline → VLSingle）

最小可行性测试环境：只采集 K8s 容器日志，1d 保留，删命名空间即清理。
与现有 `monitoring` 链路（Fluent Bit → OTel → VLSingle）并行，互不影响。

## 与链路 B 的区别

两条都是 Fluent Bit 直连 VLSingle，但使用的输出协议不同：

| 项目 | B（`test-vlogs-fluentbit`） | D（本目录） |
|------|-----------------------------|-------------|
| 输出插件 | `opentelemetry`（OTLP/HTTP） | `http`（VL 原生 JSON line） |
| 写入端点 | `/insert/opentelemetry/v1/logs` | `/insert/jsonline` |
| stream 字段 | 由 OTLP Resource/属性决定，实测 `_stream={}` | 显式 `_stream_fields=kubernetes.pod_name,kubernetes.namespace_name,kubernetes.container_name` |
| 字段映射 | OTLP body/attributes | `_msg_field=log`、`_time_field=time` |

## 组成

| 资源 | 说明 |
|------|------|
| Namespace `test-vlogs-fluentbit-native` | 测试隔离 |
| VLSingle `test-vlsingle` | VictoriaLogs 单机，`v1.53.0`，1d 保留，PVC 2Gi |
| Fluent Bit `test-fluent-bit` | 独立 DaemonSet，只 tail `/var/log/containers/*.log` |
| ClusterRole/Binding `test-fluent-bit-native` | kubernetes filter 读取 Pod 元数据 |
| HTTPRoute `test-vlsingle` | `test-vlogs-fluentbit-native.demo.internal` → VLSingle:9428 |

```
容器日志 /var/log/containers ──> Fluent Bit（DaemonSet）
                                      │ http output → /insert/jsonline
                                      ▼
                              VLSingle（2Gi，1d）
                                      │
                    https://test-vlogs-fluentbit-native.demo.internal
```

## 部署 / 清理

```bash
bash k8s/bootstrap/monitoring/test-vlogs-fluentbit-native/install.sh
bash k8s/bootstrap/monitoring/test-vlogs-fluentbit-native/uninstall.sh
```

清理会删除命名空间与 ClusterRole/ClusterRoleBinding；缓冲为 emptyDir，无 hostPath 残留。

## 访问

- Web UI: https://test-vlogs-fluentbit-native.demo.internal/select/vmui/
- 查询 API:

```bash
curl -k --resolve test-vlogs-fluentbit-native.demo.internal:443:192.168.5.250 \
  'https://test-vlogs-fluentbit-native.demo.internal/select/logsql/query?query=*&limit=5'
```

## 测试记录

### 2026-11-15 首次部署（验证通过）

| 项目 | 结果 |
|------|------|
| VLSingle `vlsingle-test-vlsingle` | Running，PVC 2Gi |
| Fluent Bit `test-fluent-bit` | 1/1 Running |
| HTTPRoute | Accepted / ResolvedRefs |
| Web UI | `GET /select/vmui/` → 200 |
| 写入 | Fluent Bit 日志出现 `HTTP status=200` |
| 日志入库 | ✅ `_msg` / `_time` / `kubernetes.*` 均正确；`_stream` 已按 Pod 三元组拆分 |

入库示例：

```json
{"_msg":"... [info] [output:http:http.0] vlsingle-test-vlsingle...:9428, HTTP status=200",
 "_stream":"{kubernetes.container_name=\"fluent-bit\",kubernetes.namespace_name=\"test-vlogs-fluentbit-native\",kubernetes.pod_name=\"test-fluent-bit-4twt2\"}",
 "_time":"2026-11-15T06:35:16.615483157Z",
 "kubernetes.container_name":"fluent-bit"}
```

结论：VL 原生 `jsonline` 入口可用，且相比 OTLP 路径能显式控制 VL stream 字段，适合对 stream 粒度有要求的场景。
