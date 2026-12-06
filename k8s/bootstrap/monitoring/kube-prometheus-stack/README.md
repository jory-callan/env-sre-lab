# kube-prometheus-stack

Prometheus 原生监控栈：Prometheus Operator + Prometheus + AlertManager + Grafana，附带 Loki（日志聚合）与 Promtail（日志采集）。

## 定位与关系

- 这是仓库里的 **Prometheus 原生方案**；当前默认监控栈是 [victoria-metrics-k8s-stack](../victoria-metrics-k8s-stack/README.md)。
- 两套栈**不要同时部署**：都会采集 ServiceMonitor/PodMonitor，指标会重复。
- 目录内的 `only-install-crd.sh` 可单独复用：只安装 Prometheus Operator CRD，供 VictoriaMetrics 栈使用，不部署 Prometheus。
- 本目录保留为已验证的完整方案，需要原生 Prometheus 时直接使用。

## 组件

| 组件 | 版本 | 存储 | 说明 |
|------|------|------|------|
| kube-prometheus-stack | 69.7.4（prometheus-operator v0.80.1） | PVC `nfs-client` 10Gi | Prometheus Operator + Prometheus + Grafana + AlertManager + CRD |
| Loki | 6.32.0 | S3（MinIO `loki` bucket） | SingleBinary 模式，日志聚合（[cache 已降配](#loki-资源配置)） |
| Promtail | 6.16.6 | — | DaemonSet，采集所有节点日志 |

## 访问入口

| 服务 | 地址 | 凭证 |
|------|------|------|
| Grafana | https://grafana.demo.internal | admin / admin |
| Prometheus | https://prometheus.demo.internal | 无认证（内网域名） |
| Loki API | https://loki.demo.internal | 无认证 |
| Loki WebUI | https://loki.demo.internal/ui/ | 实验性 UI（LogQL 查询） |

> 上表域名、`nfs-client` 存储均来自本目录 values，是按 ingress-nginx 方案配置的；与 VM 栈的 `*.demo.internal` + Gateway 方案相互独立。

## 前置条件

- `ingress-nginx` 已就绪（values 使用 `ingressClassName: nginx`）
- cert-manager 存在 `ClusterIssuer/internal-ca`
- 存在 `nfs-client` StorageClass（没有 NFS 时把 values 中的 `storageClassName` 改为集群默认 StorageClass）
- Loki 使用外部 MinIO：`minio.minio.svc.cluster.local:80`

## 部署

```bash
bash install.sh
```

脚本依次安装 kube-prometheus-stack（release `prometheus`）、Loki、Promtail，并创建 Prometheus WebUI 的 Ingress。

## 仅安装 CRD

供 VictoriaMetrics 等组件兼容 `ServiceMonitor` / `PodMonitor` / `PrometheusRule` / `Probe`，**不部署 Prometheus 栈**：

```bash
bash only-install-crd.sh
# CRD 已存在时默认跳过；需要用本目录内置版本强制刷新：
FORCE=true bash only-install-crd.sh
```

行为说明：

- 直接复用 `kube-prometheus-stack-69.7.4.tgz` 内置的 `charts/crds`，离线可用，不产生 Helm release；本地 tgz 缺失时自动从官方 Helm 仓库拉取
- 使用 `kubectl apply --server-side`，幂等
- 已存在 CRD 时默认跳过，避免内置较旧版本覆盖集群中更新的 CRD
- 如果检测到 VictoriaMetrics Operator 正在运行且 CRD 是本次新增，会自动重启它，使其加载转换器

## 配置说明

### Loki 资源配置

`values-loki.yaml` 覆盖了 chart 默认的 memcached cache 内存，适配实验室环境：

| Cache | Chart 默认 | 当前值 | K8s request |
|-------|-----------|--------|-------------|
| chunks-cache | 8192Mi | **512Mi** | 614Mi |
| results-cache | 1024Mi | **256Mi** | 307Mi |

需要调大时修改 `chunksCache.allocatedMemory` / `resultsCache.allocatedMemory`，再 `helm upgrade`。

### 数据源

Grafana 已预置 Loki 数据源（`loki-gateway:80`），Prometheus 数据源由 kube-prometheus-stack 自动配置。

### ServiceMonitor / PodMonitor 兼容

Prometheus 已配置 `serviceMonitorSelector` / `podMonitorSelector` 为空选择器（全量自发现），`serviceMonitorNamespaceSelector` / `podMonitorNamespaceSelector` 为空（跨命名空间）。任何命名空间下的 ServiceMonitor 和 PodMonitor 无需额外标签即可被发现。

### AlertManager

- 默认路由发送到飞书 webhook（`webhook2im`）
- Watchdog / InfoInhibitor 路由到 null 接收器（不发送）
- 重复间隔：4h

## 卸载

```bash
bash uninstall.sh
```

脚本会卸载 Prometheus / Loki / Promtail 三个 release 并清理 Ingress，但**不会删除 CRD**。确认不再需要时手动清理（会连带删除所有 ServiceMonitor 等对象）：

```bash
kubectl get crd | grep monitoring.coreos.com | awk '{print $1}' | xargs -r kubectl delete crd
```

## 注意事项

- k3s 内置 etcd 的 metrics 端口 (2381) 绑定 localhost，集群内无法采集，已禁用 `kubeEtcd`
- k3s 无独立 kubeControllerManager/kubeScheduler 端点，已禁用
- Helm release 名称：`prometheus`、`loki`、`promtail`
- 与 VictoriaMetrics 栈共存时只应保留一套采集器；仅复用 CRD 时不要执行本目录的 `install.sh`
