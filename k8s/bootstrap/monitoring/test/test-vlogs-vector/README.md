# test-vlogs-vector（链路 E：Vector → VLSingle）

最小可行性测试环境：只采集 K8s 容器日志，1d 保留，删命名空间即清理。
独立于现有 Fluent Bit / OTel 链路。

## 协议选择

Vector 没有 VictoriaLogs 原生 sink。VL 原生可选入口里，最贴近原生、且能显式控制 stream 字段的是：

- **HTTP sink + `/insert/jsonline`**（VL 原生 JSON stream API）← 本目录采用
- Elasticsearch sink + `/insert/elasticsearch/`（VL 兼容 ES bulk，非原生）
- OTLP（Vector 无 OTel 输出 sink，不适用）

因此这里用 `http` sink，`_stream_fields` 直接写在 URI 上，和 Fluent Bit native 链路一致。

## 组成

| 资源 | 说明 |
|------|------|
| Namespace `test-vlogs-vector` | 测试隔离 |
| VLSingle `test-vlsingle` | VictoriaLogs 单机，`v1.53.0`，1d 保留，PVC 2Gi |
| Vector `test-vector` | `0.61.0-debian`，DaemonSet，`kubernetes_logs` source |
| ClusterRole/Binding `test-vector` | 读取 Pod/Namespace/Node 元数据 |
| HTTPRoute `test-vlsingle` | `test-vlogs-vector.demo.internal` → VLSingle:9428 |

```
容器日志 /var/log/pods ──> Vector（kubernetes_logs source）
                                │ remap 加 log_source
                                │ http sink → /insert/jsonline
                                ▼
                        VLSingle（2Gi，1d）
                                │
                      https://test-vlogs-vector.demo.internal
```

Vector 配置要点（`manifests.yaml` 内 ConfigMap）：

- `uri` 中 `_stream_fields=kubernetes.pod_name,kubernetes.pod_namespace,kubernetes.container_name`
- `_msg_field=message`、`_time_field=timestamp`（Vector 规范化后的字段名）
- `encoding.codec=json` + `framing.method=newline_delimited` + gzip

## 部署 / 清理

```bash
bash k8s/bootstrap/monitoring/test-vlogs-vector/install.sh
bash k8s/bootstrap/monitoring/test-vlogs-vector/uninstall.sh
```

## 访问

- Web UI: https://test-vlogs-vector.demo.internal/select/vmui/
- 查询 API:

```bash
curl -k --resolve test-vlogs-vector.demo.internal:443:192.168.5.250 \
  'https://test-vlogs-vector.demo.internal/select/logsql/query?query=*&limit=5'
```

## 测试记录

### 2026-11-15 首次部署（验证通过）

| 项目 | 结果 |
|------|------|
| VLSingle `vlsingle-test-vlsingle` | Running，PVC 2Gi |
| HTTPRoute | Accepted / ResolvedRefs |
| Vector `test-vector` | 1/1 Running，`0.61.0` |
| Web UI | `GET /select/vmui/` → 200 |
| 日志入库 | ✅ 326,327 行、572 次请求、0 错误 |

启动排障记录：镜像默认加载 `/etc/vector/vector.yaml`，而配置挂在 `/etc/vector/vector.toml`，
导致启动时报 `No sources defined in the config`。已在容器 `args` 中显式指定
`--config /etc/vector/vector.toml`，改完需 `kubectl rollout restart ds/test-vector`
（ConfigMap 更新不会自动重启 Pod）。

入库示例：

```json
{"_msg":"2026/11/15 08:53:56 REQUEST: GET /ping | 200",
 "_stream":"{kubernetes.container_name=\"kdebug\",kubernetes.pod_name=\"kdebug-dbbbff775-6cssz\",kubernetes.pod_namespace=\"app-kdebug\"}",
 "_time":"2026-11-15T08:53:56.045503854Z",
 "file":"/var/log/pods/app-kdebug_kdebug-dbbbff775-6cssz_.../kdebug/5.log",
 "kubernetes.container_id":"containerd://...",
 "kubernetes.namespace_labels.name":"app-kdebug"}
```

说明：Vector 从 `/var/log/pods` 读取历史文件，首次启动会回放已有日志；`_stream` 按 URI 中的
`_stream_fields` 生成，字段名是 Vector 的 `kubernetes.pod_namespace`（不是 Fluent Bit 的
`kubernetes.namespace_name`）。
