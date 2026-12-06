# test-vlogs-fluentbit（链路 B：Fluent Bit → VLSingle）

最小可行性测试环境：只采集 K8s 容器日志，1d 保留，删命名空间即清理。
与现有 `monitoring` 链路（Fluent Bit → OTel → VLSingle）并行，互不影响。

## 组成

| 资源 | 说明 |
|------|------|
| Namespace `test-vlogs-fluentbit` | 测试隔离 |
| VLSingle `test-vlsingle` | VictoriaLogs 单机，`v1.53.0`，1d 保留，PVC 2Gi |
| Fluent Bit `test-fluent-bit` | 独立 DaemonSet，只 tail `/var/log/containers/*.log` |
| ClusterRole/Binding `test-fluent-bit` | kubernetes filter 读取 Pod 元数据 |
| HTTPRoute `test-vlsingle` | `test-vlogs-fluentbit.demo.internal` → VLSingle:9428 |

```
容器日志 /var/log/containers ──> Fluent Bit（DaemonSet）
                                      │ OTLP/HTTP /insert/opentelemetry/v1/logs
                                      ▼
                              VLSingle（2Gi，1d）
                                      │
                        https://test-vlogs-fluentbit.demo.internal
```

## 与现有链路的差异

| 项目 | 现有（monitoring） | 本测试 |
|------|--------------------|--------|
| 采集范围 | 容器日志 + 节点日志 + systemd journal | 仅容器日志 |
| 缓冲位置 | hostPath `/var/lib/fluent-bit` | emptyDir（Pod 删除即清理） |
| 写入路径 | Fluent Bit → OTel Collector → VLSingle | Fluent Bit → VLSingle（直写 OTLP） |
| 采集配置 | 独立 Helm values | 本目录 ConfigMap |

不复用现有 Fluent Bit 的 position DB，不会干扰现有链路。

## 部署 / 清理

```bash
bash k8s/bootstrap/monitoring/test-vlogs-fluentbit/install.sh
bash k8s/bootstrap/monitoring/test-vlogs-fluentbit/uninstall.sh
```

## 访问

- Web UI: https://test-vlogs-fluentbit.demo.internal/select/vmui/
- 查询 API:

```bash
curl -k --resolve test-vlogs-fluentbit.demo.internal:443:192.168.5.250 \
  'https://test-vlogs-fluentbit.demo.internal/select/logsql/query?query=*&limit=5'
```

## 测试记录

### 2026-11-15 首次部署（验证通过）

| 项目 | 结果 |
|------|------|
| VLSingle `vlsingle-test-vlsingle` | Running，PVC 2Gi |
| Fluent Bit `test-fluent-bit` | 1/1 Running |
| HTTPRoute | Accepted / ResolvedRefs |
| Web UI | `GET /select/vmui/` → 200 `text/html` |
| 日志入库 | ✅ 成功，示例：`{"_msg":"... REQUEST: GET /ping | 200","_time":"...","kubernetes.container_name":"kdebug",...}` |

说明：日志已带 `kubernetes.*` 元数据与 `log_source=container`，与现有 OTel 链路字段结构一致，可直接对比。

> VLSingle 自带 `-retentionPeriod=1d`，测试结束删除命名空间即可，PVC 随命名空间回收。
