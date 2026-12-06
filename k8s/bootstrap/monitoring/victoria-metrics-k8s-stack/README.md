# victoria-metrics-k8s-stack

一体化 VictoriaMetrics 监控栈：指标采集 + 日志采集 + 链路追踪 + 展示 + 告警。

## 组件

| 组件 | 类型 | 说明 |
|------|------|------|
| VMAgent | 指标采集 | 自动发现 VMServiceScrape/VMPodScrape，20s 间隔；兼容 ServiceMonitor/PodMonitor（见下） |
| VMSingle | 指标存储 + 查询 | Prometheus 兼容 API，7d 保留，PVC 10Gi |
| VLSingle | 日志存储 | VictoriaLogs 单实例，7d 保留，PVC 10Gi |
| VTSingle | trace 存储 + 查询 | VictoriaTraces 单实例，7d 保留，PVC 10Gi，服务端口 10428 |
| VMAlert | 告警规则引擎 | 30s 评估间隔 |
| AlertManager | 告警通知 | 飞书 webhook |
| Grafana | 展示 | 5 个内置数据源，PVC 5Gi |
| kube-state-metrics | 集群状态 | Deployment |
| Node Exporter | — | 默认禁用（与 kube-prometheus-stack 共存避免 host:9100 冲突） |
| VLAgent | — | 默认禁用（日志采集由 fluent-bit 负责） |

## Prometheus CRD 兼容（ServiceMonitor / PodMonitor）

VMAgent 原生使用 VictoriaMetrics 的 `VMServiceScrape` / `VMPodScrape`。想让应用继续使用 Prometheus 生态的 `ServiceMonitor` / `PodMonitor`，需要两部分同时具备：

1. 集群安装 Prometheus Operator CRD（**只装 CRD，不部署 Prometheus**）；
2. VM Operator 的 converter 把 `ServiceMonitor` / `PodMonitor` / `Probe` / `PrometheusRule` 转换成对应的 VM CR。

converter 由 `victoria-metrics-operator.operator.disable_prometheus_converter: false` 控制，默认就是开启的；真正缺的是 CRD。`install.sh` 会先调用同级 [kube-prometheus-stack/only-install-crd.sh](../kube-prometheus-stack/only-install-crd.sh)，直接复用 `kube-prometheus-stack-69.7.4.tgz` 内置的 CRD（chart 69.7.4 / prometheus-operator v0.80.1），不产生 Helm release；tgz 不在仓库中，缺失时会自动从官方 Helm 仓库拉取。

手动安装：

```bash
bash k8s/bootstrap/monitoring/kube-prometheus-stack/only-install-crd.sh
# 已存在时默认跳过；需要用内置版本强制刷新时：
# FORCE=true bash k8s/bootstrap/monitoring/kube-prometheus-stack/only-install-crd.sh
```

也可以改用官方 CRD-only chart（需要联网，只装 CRD）：

```bash
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo update
helm upgrade --install prometheus-operator-crds prometheus-community/prometheus-operator-crds \
  -n monitoring --version 33.0.2
```

注意事项：

- 不要安装完整的 `kube-prometheus-stack`：会再起一套 Prometheus/Alertmanager，与 VM 栈重复采集；只安装 CRD 即可。
- values 中 VMAgent 增加了 `serviceScrapeNamespaceSelector: {}` / `podScrapeNamespaceSelector: {}` 等空选择器，表示**匹配所有命名空间**；不配时只会在 `monitoring` 命名空间内选取。
- converter 默认不建立 ownerReference（`enable_converter_ownership: false`），删除 ServiceMonitor 不会自动删除转换出的 VMServiceScrape，需要手动清理；需要自动联动时可在 operator values 中改为 `true`。
- 同一个服务不要同时提供 VMServiceScrape 和 ServiceMonitor，否则会被采集两次。
- 如果 operator 已经在运行、本轮才补装 CRD，必须重启 operator 才会加载 Prometheus CRD 的 informer/webhook；共享脚本会自动检测并重启。
- CRD 由 `kubectl apply --server-side` 直接安装，不产生 Helm release；已存在时默认跳过，避免内置较旧版本覆盖集群中更新的 CRD。

## 架构

```
┌─────────────────────────────────────────────────────────────────────┐
│                             Grafana                                 │
│  数据源: PromQL + MetricsQL + LogsQL + Alertmanager + VictoriaTraces │
│  插件: victoriametrics-metrics-datasource + logs-datasource          │
└───┬──────────┬──────────────┬──────────────────────┬────────────────┘
    │          │              │                      │
┌───▼────┐ ┌──▼─────┐ ┌──────▼─────────┐ ┌──────────▼─────────┐
│VMSingle│ │VMAlert │ │  VLSingle       │ │  VTSingle           │
│指标存储 │ │告警引擎│ │  日志存储        │ │  trace 存储（10428） │
└───┬────┘ └────────┘ └──────┬──────────┘ └──────────▲─────────┘
    │                        │                      │
┌───▼────┐                   │                      │
│VMAgent │                   │                      │
│采集器   │                   │                      │
└────────┘                   │                      │
                    fluent-bit → VLSingle   OTel → VTSingle
```

## Cluster 模式（VMCluster / VLCluster）

当前 values 部署的是单机版 `VMSingle` / `VLSingle` / `VTSingle`：单进程 + 单 PVC，没有副本，属于能跑通但无高可用的实验室形态。chart 内置了集群版开关（`vmcluster.enabled` / `vlcluster.enabled` / `vtcluster.enabled`），默认关闭，本节说明其原理与切换方式。

### VMCluster：分片 + 可选副本

Operator 会为一个 VMCluster 资源创建三组工作负载：

| 组件 | 职责 | K8s 形态 |
|------|------|----------|
| vminsert | 无状态写入口，对 metric name + labels 做一致性哈希，把整个 series 固定到一个分片 | Deployment（无 PVC） |
| vmstorage | 有状态存储节点，只持有自己那份分片，节点之间互不通信、不共享数据（shared-nothing） | StatefulSet，每副本一个独立 PVC |
| vmselect | 无状态查询入口，向**所有**分片并行查询，合并结果并去重 | StatefulSet（chart 默认为 select cache 挂 PVC） |

**写入与复制**

- `-replicationFactor=N`（chart 默认 `2`）让 vminsert 为每个样本额外写 N 份副本，按顺序写到不同 vmstorage（A→B→C），故障节点跳过。
- 只有 `replicationFactor > 1` 才是多副本；`replicationFactor=1` 时每台存储只有自己那份分片。
- 副本是异步多写，没有 Raft/Paxos 共识；存储节点故障时 vminsert 会把新数据改路由到存活节点，恢复后**不会自动补齐缺失副本**（官方 FAQ 明确说明）。

**后端地址发现**

- vminsert 和 vmselect 都通过 `-storageNode=<host:port>` 列表获知后端；vmselect 会查询列表中的全部分片。
- OSS 版是静态列表，扩缩容需更新参数并重启前端；Operator 用 headless Service 的 per-pod DNS 注入该列表；自动发现/热更新是企业版能力。
- `vmauth` 或 K8s Service 只是在无状态前端之间做负载均衡，不参与分片。

**扩缩容与重平衡**

- 一致性哈希只重映射一部分 series，但**不会迁移老数据**；查询因为会扇出到所有分片，结果仍然完整。
- 缩容/下线顺序：先从前端 `-storageNode` 列表移除 → 等 retention 过期 → 再删除节点。顺序反了，该节点上的历史数据会直接查不到。
- 可用性 ≠ 数据完整：节点缺失时 vmselect 默认标记 `isPartial: true`，需要配 `-replicationFactor`（与写入端一致）才会把响应视为完整。

### VLCluster：只有分片，没有副本

VictoriaLogs 集群同样是 `vlinsert` / `vlselect` / `vlstorage` 三角色，但有一个关键差异：**vlinsert 只做分片，不做复制**，官方文档明确说明它不会在 vlstorage 之间复制日志，也没有 `replicationFactor` 参数。

- 写入侧：某台 vlstorage 不可用时，新日志改写到剩余节点，写入不中断。
- 查询侧：只要有一台 vlstorage 不可用就返回 `502`（除非显式开启 partial response），以保证查询结果完整。
- 真正的冗余要靠 **vlagent 将日志双写到两套独立集群/AZ** + `vmauth` 切换查询，或依赖定期备份。
- 因此 VM 的“RF=2 容忍丢一台”结论**不适用于 VLCluster**。

### 如何切换到集群模式

```yaml
vmsingle:
  enabled: false
vmcluster:
  enabled: true
  spec:
    retentionPeriod: "7d"
    replicationFactor: 2          # 每样本副本数，需 <= vmstorage 副本数
    vmstorage:
      replicaCount: 3             # 存储分片数，建议 >=3 且分布在不同的节点/可用区
      storage:
        volumeClaimTemplate:
          spec:
            resources:
              requests:
                storage: 10Gi
    vmselect:
      replicaCount: 2             # 无状态，按查询量扩容
    vminsert:
      replicaCount: 2             # 无状态，按写入量扩容

vlsingle:
  enabled: false
vlcluster:
  enabled: true
  spec:
    vlstorage:
      replicaCount: 3
      retentionPeriod: "7d"
      storage:
        volumeClaimTemplate:
          spec:
            resources:
              requests:
                storage: 10Gi
    vlselect:
      replicaCount: 2
    vlinsert:
      replicaCount: 2
```

注意事项：

- `vmsingle` 与 `vmcluster` 互斥（chart 会直接报错），`vlsingle` 与 `vlcluster` 同理，切换时必须同时关闭单机对应项。
- **`replicaCount` 是进程/分片节点数量，`replicationFactor` 才是数据副本份数**，两者不要混淆。VLCluster 没有复制因子，只有 `replicaCount`。
- Grafana 的默认数据源无需手改：chart 会按 `.vm.read` / `.vl.read` 自动解析到 `vmselect` / `vlselect`（单机模式下解析到 `vmsingle` / `vlsingle`），trace 数据源自动指向 `vtsingle` 的 Jaeger 兼容接口。
- 存储仍是 `local-path` 时，PVC 绑定具体节点，集群模式建议配合节点反亲和把 vmstorage/vlstorage 分散到不同节点；切换 NFS 前需确认读写放大与延迟。
- 集群模式组件更多（写入、查询、存储各多副本），原有 `resources` 的 requests/limits 需要重新评估。

## 访问入口

通过 Envoy Gateway 的 `Gateway/infra-gateway/gw` 暴露（HTTPS listener `*.demo.internal`，证书由 cert-manager `internal-ca` 自动签发）。

| 服务 | 地址 | 凭证 |
|------|------|------|
| Grafana | https://grafana.demo.internal | admin / admin123 |
| Metrics API | https://metrics.demo.internal | 无认证 |
| Logs API | https://logs.demo.internal | 无认证 |
| Traces API | https://traces.demo.internal | 无认证 |

对应的 HTTPRoute（`monitoring` 命名空间）：`vm-grafana`、`vmsingle-monitoring`、`vlsingle-monitoring`、`vtsingle-monitoring`。VTSingle 同时提供 Jaeger 兼容查询接口，例如 `/select/jaeger/api/services`。

## Grafana 数据源（自动配置）

| 数据源 | 类型 | 说明 |
|--------|------|------|
| VictoriaMetrics | `prometheus` | 标准 PromQL 查询，无需插件，默认数据源 |
| VictoriaMetrics (Native) | `victoriametrics-metrics-datasource` | MetricsQL 原生查询，需插件 |
| VictoriaLogs | `victoriametrics-logs-datasource` | LogsQL 日志查询，需插件 |
| Alertmanager | `alertmanager` | 告警状态查询，chart 自动注入 |
| VictoriaTraces | `jaeger` | trace 查询，指向 VTSingle 的 Jaeger 兼容接口，chart 自动注入 |

插件通过 initContainer 自动从 gh-proxy.com 下载。

## 前置条件

- `Gateway/infra-gateway/gw` 已就绪（先执行 `k8s/bootstrap/envoy-gateway/install.sh`）
- cert-manager 开启 Gateway API 集成，存在 `ClusterIssuer/internal-ca`
- 集群存在默认 StorageClass（当前为 `local-path`）
- Prometheus Operator CRD 由 `install.sh` 调用同级 `kube-prometheus-stack/only-install-crd.sh` 自动安装，无需手工前置

## 存储

各 PVC 使用集群默认 StorageClass。如需切回 NFS，取消 [values-vmstack.yaml](file:///Users/czw/mygithub/public-repo/env-sre-lab/k8s/bootstrap/monitoring/victoria-metrics-k8s-stack/values-vmstack.yaml) 中 `# storageClassName: nfs-client` 的注释即可。

## 部署

`install.sh` 依次执行：创建命名空间 → 调用 `kube-prometheus-stack/only-install-crd.sh` 安装 CRD → 安装 VM 栈。

```bash
cd k8s/bootstrap/monitoring/victoria-metrics-k8s-stack
bash install.sh
```

## 验证

```bash
kubectl -n monitoring get pods
helm list -n monitoring | grep -E 'vm|prometheus'

# ServiceMonitor 应被转换成 VMServiceScrape（任意命名空间）
kubectl get servicemonitor -A
kubectl get vmservicescrape -A

# VMAgent 对 fluent-bit / otel-collector / vtsingle 的 target 应为 up
kubectl -n monitoring port-forward svc/vmagent-monitoring 8429:8429
curl -s localhost:8429/targets | grep -E 'fluent-bit|otel-collector|vtsingle'

# 域名访问（网关 VIP 192.168.5.250）
curl -k --resolve grafana.demo.internal:443:192.168.5.250 https://grafana.demo.internal/api/health
curl -k --resolve metrics.demo.internal:443:192.168.5.250 https://metrics.demo.internal/health
curl -k --resolve logs.demo.internal:443:192.168.5.250 https://logs.demo.internal/health

# VictoriaTraces 的 Jaeger 兼容查询接口
curl -k --resolve traces.demo.internal:443:192.168.5.250 https://traces.demo.internal/select/jaeger/api/services
```

> VMSingle 默认有 30s latency offset，指标写入后约 30s 才能查到。

## 卸载

```bash
bash uninstall.sh
```

Prometheus Operator CRD 是集群级资源，由 `only-install-crd.sh` 直接 apply，不随 `uninstall.sh` 删除。确认不再需要兼容模式、且没有其他组件依赖时，再手动删除（会连带删除所有 ServiceMonitor 等对象）：

```bash
kubectl delete crd -l app.kubernetes.io/part-of=kube-prometheus-stack 2>/dev/null
# 或按具体 CRD 名删除
kubectl get crd | grep monitoring.coreos.com | awk '{print $1}' | xargs -r kubectl delete crd
```

## Service 命名规则

通过 `fullnameOverride: "monitoring"` 统一命名，VM 组件 Service 名为 `<component>-monitoring`（Grafana 子 chart 不受该覆盖影响，仍为 `vm-grafana`）：

| 组件 | Service 名 | 端口 |
|------|-----------|------|
| VMSingle | vmsingle-monitoring | 8428 |
| VLSingle | vlsingle-monitoring | 9428 |
| VTSingle | vtsingle-monitoring | 10428 |
| VMAgent | vmagent-monitoring | 8429 |
| VMAlert | vmalert-monitoring | 8080 |
| VMAlertmanager | vmalertmanager-monitoring | 9093 |
| Grafana | vm-grafana | 80 |

集群内其他服务连接 VM 组件时使用 `<service>.monitoring:<port>` 格式。

## 注意事项

- k3s 无独立 kube-controller-manager/kube-scheduler endpoints，相关面板无数据
- 告警链路：VMAlert → AlertManager → 飞书 webhook（`http://webhook2im.webhook2im:3000/alertmanager`）
  - 该 webhook 依赖 `webhook2im` 命名空间中的服务；未部署时告警投递失败但不会影响监控栈运行
- Chart 自动加载 kube-prometheus 系列 Dashboard（含 VM/Node/Pod/Cluster 等），并额外加载 `victoriatraces-single-node` Dashboard
- `defaultDashboards.sources` / `defaultRules.sources` 中新增 VictoriaTraces 相关项（Dashboard `victoriatraces-single-node`，告警规则 `victoriatraces` / `vthealth`），全部走 `gh-proxy.com` 镜像
- `sync-job` 是 post-upgrade hook，会从外部源拉取 Dashboard 和告警规则。直连 `raw.githubusercontent.com` 在国内可能长时间挂起，导致 `helm upgrade` 超过 `--timeout` 后把 release 标记为 failed。values 中已把同步源改走 `gh-proxy.com` 镜像（与 Grafana 插件下载一致），正常约 1 分钟内完成；如需恢复官方源，删除 `defaultDashboards.sources` / `defaultRules.sources` 覆盖块即可

## 原始资源

- Chart: `https://github.com/VictoriaMetrics/helm-charts/tree/master/charts/victoria-metrics-k8s-stack`
- Version: 0.85.9 (app v1.146.0)
- 文档: https://docs.victoriametrics.com/helm/victoriametrics-k8s-stack/
