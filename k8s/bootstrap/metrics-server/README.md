# metrics-server — 资源指标 API

为集群提供 `metrics.k8s.io/v1beta1`（Metrics API），是 `kubectl top` 和 **HPA（Resource 类型）** 的数据来源。

k3s 自带的 metrics-server 已在 `/etc/rancher/k3s/config.yaml` 的 `disable` 列表中关闭，本目录用 Helm 独立部署，版本不再跟随 k3s。

## 版本

| 项 | 值 |
|----|----|
| Helm chart | 3.14.0（本地 `metrics-server-3.14.0.tgz`） |
| 镜像 | `registry.k8s.io/metrics-server/metrics-server:v0.9.1` |
| 兼容性 | metrics-server 0.9.x 支持 k8s 1.34+，当前集群 v1.36.5 |

## k3s 相关配置

| 配置 | 原因 |
|------|------|
| `--kubelet-insecure-tls` | k3s kubelet serving 证书自签名，否则 APIService 一直 unhealthy |
| `--kubelet-preferred-address-types=InternalIP` | 节点 Hostname `ubuntu24` 不可解析，只有 InternalIP 可达（chart 默认值已含） |
| k3s `disable: metrics-server` | **必须保留**。内置版与独立版会抢同一个 APIService，症状是 `kubectl top` 时好时坏 |

## 部署

```bash
bash k8s/bootstrap/metrics-server/install.sh
```

脚本会：下载缺失的 chart → 检查 k3s 是否已禁用内置版 → `helm upgrade --install` 到 `kube-system` → 等待 APIService 可用 → `kubectl top nodes` 验证。

### 验证

```bash
kubectl -n kube-system get pods -l app.kubernetes.io/name=metrics-server
kubectl get apiservice v1beta1.metrics.k8s.io
kubectl top nodes
kubectl top pods -A
kubectl get --raw /apis/metrics.k8s.io/v1beta1/nodes | head -c 200
```

## 与 monitoring 的关系

VictoriaMetrics 里的 `container_*` 是时序数据，**不能**替代 Metrics API。HPA 与 `kubectl top` 只认 APIService，两者并存、互不冲突：

- 看历史与大盘 → vmsingle / Grafana
- 自动扩缩容、CLI 资源视图 → metrics-server

## 注意

1. HPA 依赖 Pod 的 `resources.requests`，未声明时 CPU 利用率无法计算。
2. `--metric-resolution` 保持 15s，不要调到 5s 以下（kubelet summary API 压力大）。
3. 节点预留了 `system-reserved` / `kube-reserved`，容量计算以 requests 为准。

## 清理

```bash
bash k8s/bootstrap/metrics-server/uninstall.sh
```
