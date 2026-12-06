# test-vlogs-vlagent（链路 A：VLAgent → VLSingle）

最小可行性测试环境：只采集 K8s 容器日志，1d 保留，删命名空间即清理。
与现有 `monitoring` 链路（Fluent Bit → OTel → VLSingle）完全隔离。

## 组成

| 资源 | 说明 |
|------|------|
| Namespace `test-vlogs-vlagent` | 测试隔离 |
| VLSingle `test-vlsingle` | VictoriaLogs 单机，`v1.53.0`，1d 保留，PVC 2Gi |
| VLAgent `test-vlagent` | DaemonSet + `k8sCollector`，采集本节点容器日志，写 `/insert/native` |
| HTTPRoute `test-vlsingle` | `test-vlogs-agent.demo.internal` → VLSingle:9428 |

```
容器日志 /var/log/containers ──> VLAgent（DaemonSet，k8sCollector）
                                      │ /insert/native
                                      ▼
                              VLSingle（2Gi，1d）
                                      │
                          https://test-vlogs-agent.demo.internal
```

## 部署 / 清理

```bash
bash k8s/bootstrap/monitoring/test-vlogs-vlagent/install.sh
bash k8s/bootstrap/monitoring/test-vlogs-vlagent/uninstall.sh
```

清理 = 删除命名空间；VLAgent 缓冲为默认 ephemeral（emptyDir），不落 hostPath，无残留。

## 访问

- Web UI: https://test-vlogs-agent.demo.internal/select/vmui/
- 查询 API:

```bash
curl -k --resolve test-vlogs-agent.demo.internal:443:192.168.5.250 \
  'https://test-vlogs-agent.demo.internal/select/logsql/query?query=*&limit=5'
```

## 测试记录

### 2026-11-15 首次部署

| 项目 | 结果 |
|------|------|
| VLSingle `vlsingle-test-vlsingle` | Running，PVC 2Gi |
| HTTPRoute | Accepted / ResolvedRefs |
| VLAgent `vlagent-test-vlagent` | Running（机器恢复后镜像拉取完成） |
| 日志入库 | ✅ 成功，`_stream` 默认使用 `kubernetes.container_name / pod_name / pod_namespace` |

入库示例：

```json
{"_msg":"... HTTP status=200",
 "_stream":"{kubernetes.container_name=\"fluent-bit\",kubernetes.pod_name=\"fluent-bit-test-...\",kubernetes.pod_namespace=\"test-vlogs-fluentbit\"}",
 "_time":"2026-11-15T08:36:09.631691894Z",
 "kubernetes.container_id":"containerd://...",
 "kubernetes.pod_ip":"10.42.0.67"}
```

自定义 stream 字段：在 `spec.extraArgs` 增加 `kubernetesCollector.streamFields`，详见
`victoria-metrics-k8s-stack` 的 README 或在 VLAgent CR 上直接配置。
