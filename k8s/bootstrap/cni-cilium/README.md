# Cilium — eBPF CNI + kubeProxyReplacement + Hubble

Cilium 提供 Pod 网络（CNI）、Service 负载均衡（替换 kube-proxy）以及 Hubble 流量可视化。
k3s 自身的 flannel / servicelb / kube-proxy 全部关闭，网络平面由 Cilium 接管；
**LoadBalancer 层默认不装**，留给外部实现（未来使用 MetalLB）。

## 架构位置

```
k3s 单节点 192.168.5.200 / ens224 ── Cilium (eBPF, KPR) ── Pod 网络 10.42.0.0/16
                                          └── Hubble Relay / UI
```

## Cilium / Kubernetes 版本对应

Cilium 官方只用固定区间的 k8s 版本跑 e2e，超出区间的组合属于「可能可用但未验证」。

| Cilium 版本线 | 官方 e2e 覆盖的 k8s | 说明 |
|---|---|---|
| 1.18（1.18.11 ~ 1.18.15） | 1.30 – 1.33 | 落后本集群 3 个 minor，不建议 |
| 1.19（1.19.0 ~ 1.19.8） | 1.32 – 1.35 | 仍不覆盖 1.36 |
| **1.20（1.20.4）** | **1.33 – 1.36** | 本仓库采用；唯一覆盖 k8s 1.36 的稳定线 |

本集群为 k3s `v1.36.5+k3s1`，因此固定在 **Cilium 1.20.4**。

依据：
- https://docs.cilium.io/en/stable/network/kubernetes/compatibility/
- https://raw.githubusercontent.com/cilium/cilium/v1.18/.github/actions/eks/k8s-versions.yaml
- https://raw.githubusercontent.com/cilium/cilium/v1.19/.github/actions/eks/k8s-versions.yaml
- https://raw.githubusercontent.com/cilium/cilium/v1.20/.github/actions/eks/k8s-versions.yaml

升级 Cilium 时同步修改 `install.sh` 里的 `CILIUM_VERSION` 并更新本表。

## 前置条件

- [x] k3s 已安装，`/etc/rancher/k3s/config.yaml` 内有：
  ```yaml
  disable:
    - servicelb     # LoadBalancer 交给外部实现
    - network-policy
  disable-kube-proxy: true   # 由 kubeProxyReplacement 接管; 注意 disable 列表不接受 kube-proxy
  flannel-backend: "none"
  ```
  由 [install-k3s.sh](../../../provisioning/scripts/linux/k3s-single/install-k3s.sh) 写入。
- [x] helm / kubectl 可用
- [x] 节点能访问 zot（`192.168.5.103:20000`，quay.io 已在该 registry 配置 mirror）

## 部署

```bash
cd k8s/bootstrap/cilium

bash install.sh              # 只装 CNI + KPR + Hubble(relay/metrics)
bash install.sh --ui         # 额外装 Hubble UI，并 apply hubble.demo.internal 的 HTTPRoute
bash install.sh --lb         # 额外启用 Cilium LB-IPAM（192.168.5.250 池 + L2 宣告）
bash install.sh --ui --lb    # 两者都装
```

| 参数 | 默认 | 作用 |
|---|---|---|
| 无 | ✅ | CNI + kubeProxyReplacement + Hubble（不含 UI、不含 LB-IPAM） |
| `--ui` | | `hubble.ui.enabled=true`，并 apply `httproute-ui.yaml` |
| `--lb` | | `l2announcements.enabled=true`，并 apply `lb-ipam.yaml` |

脚本具备幂等性（`helm upgrade --install`），重复执行安全。

## 配置说明

### values.yaml

| 参数 | 值 | 说明 |
|------|-----|------|
| `kubeProxyReplacement` | `"true"` | 由 Cilium 接管 ClusterIP/NodePort/LoadBalancer |
| `k8sServiceHost` / `k8sServicePort` | `192.168.5.200` / `6443` | KPR 模式下必须直连 API server；**节点 IP 变了要同步改** |
| `rollOutCiliumPods` | `true` | configmap 变更后自动滚动 agent，保证 `--lb/--ui` 切换真正生效 |
| `routingMode` | `native` | 不使用隧道封装 |
| `ipv4NativeRoutingCIDR` | `10.42.0.0/16` | native routing 下的 Pod 网段 |
| `autoDirectNodeRoutes` | `true` | 自动维护节点间 Pod 路由 |
| `bpf.masquerade` | `true` | BPF 做 SNAT |
| `cni.exclusive` | `false` | 不清理其他 CNI 配置 |
| `ipam.mode` | `cluster-pool` | 每节点从 `10.42.0.0/16` 分 `10.42.x.0/24` |
| `l2announcements.enabled` | `false` | 默认关；`--lb` 时打开 |
| `hubble.enabled` / `relay` | `true` | 默认装 relay 和指标 |
| `hubble.ui.enabled` | `false` | 默认关；`--ui` 时打开 |
| `operator.replicas` | `1` | 单节点 2C5G 省资源 |

### lb-ipam.yaml（仅 `--lb`）

| 资源 | apiVersion | 作用 |
|------|------------|------|
| `CiliumLoadBalancerIPPool` | `cilium.io/v2` | 地址池 `192.168.5.250` |
| `CiliumL2AnnouncementPolicy` | `cilium.io/v2alpha1` | 在 `ens224` 上对 VIP 做 ARP 宣告 |

**LB 生效需要三个条件，缺一不可：**

| 条件 | 位置 | 缺失时的现象 |
|---|---|---|
| `l2announcements.enabled: true` | `values.yaml`（由 `--lb` 注入） | 池照样能分配 IP，但**没有节点应答 VIP 的 ARP**，局域网访问超时 |
| `CiliumLoadBalancerIPPool` | `lb-ipam.yaml` | Service 的 `EXTERNAL-IP` 一直 `<pending>`，status 里是 `reason: no_pool` |
| `CiliumL2AnnouncementPolicy`，且 `interfaces` 匹配真实网卡 | `lb-ipam.yaml` | IP 分到了，但 ARP 无人应答（announcer 静默空转，不报错） |

> ⚠️ **最容易踩的坑**：只 `kubectl apply -f lb-ipam.yaml`，但 values 里没开 `l2announcements.enabled`（或没带 `--lb` 重跑）。
> 此时 CR 存在、IP 也能分配，`kubectl get svc` 看起来完全正常，实际完全不通。
> **LB 的启用必须在 values 里也打开，只 apply CR 没有任何效果。**

注意：

1. 单 IP 必须用 `start` / `stop` 写法。写成 `cidr: 192.168.5.250/32` 时首末地址保留规则会导致池为空。
2. `interfaces` 是正则列表，必须匹配实际上联网卡（本机 `ens224`）。
3. 池里的地址必须在 DHCP 范围之外，否则 L2 宣告会和占用该地址的设备互抢 ARP。

### 与 MetalLB 的关系（**必须二选一**）

两者同时存在会出问题，而且**不会报错，只表现为间歇性网络抖动**：

- **地址分配冲突**：MetalLB 和 Cilium LB IPAM 都会给同一个 `type=LoadBalancer` 的 Service 写 `status.loadBalancer.ingress`。
- **ARP 宣告冲突**：Cilium 的 L2 announcer 判断是否宣告的规则是（`pkg/l2announcer/l2announcer.go`）：
  ```go
  // 有 loadBalancerClass 且不是 Cilium 自己的 -> 忽略
  if svc.LoadBalancerClass != nil &&
     *svc.LoadBalancerClass != "io.cilium/l2-announcer" { return }
  // 其余（包括 loadBalancerClass 为 nil，即 MetalLB 默认接管的 Service）-> 会宣告
  ```
  MetalLB 默认接管的正是"没有 `loadBalancerClass`"的 Service，所以只要 `l2announcements.enabled=true` 且策略匹配，
  **Cilium 会连 MetalLB 分出来的 VIP 一起做 ARP 应答** → 同一 VIP 两个应答方，客户端 ARP 缓存来回翻转，
  连接时通时断、TLS 会话随机重置，`kubectl get svc` 却始终正常。

**切换方式（互斥）：**

```bash
# 切到 Cilium LB：values 开 L2 + apply CR
bash install.sh --lb

# 切到 MetalLB：values 关 L2（不带 --lb 重跑）+ 删掉 Cilium 的两个 CR
bash install.sh
kubectl delete -f lb-ipam.yaml
```

切换时两步必须同时做，不要只做一半（只关 L2 会留下"有池无宣告"，只删 CR 会留下"L2 空转"）。

**如果确实需要长期共存**（按 Service 选择，而不是全局切换）：给 Cilium 管的 Service 显式加 class，
MetalLB 用默认类：

```yaml
spec:
  type: LoadBalancer
  loadBalancerClass: io.cilium/l2-announcer
```

MetalLB 默认会跳过带 `loadBalancerClass` 的 Service，Cilium 只处理带自己 class 的 Service，两者互不越界。

### httproute-ui.yaml（仅 `--ui`）

Hubble UI 的入口，挂在 Envoy Gateway 的 `infra-gateway/gw` 上：

```yaml
hostnames: [hubble.demo.internal]
backendRefs: [{ name: hubble-ui, port: 80 }]   # kube-system 里的 Service
```

Gateway 的 HTTPS listener hostname 是 `*.shared.internal`，所以 `hubble.demo.internal`
实际只走 HTTP listener（80），不提供 TLS。需要 HTTPS 就改成 `hubble.shared.internal`。

`httproute-ui.yaml` 里的 Gateway 名/命名空间可用环境变量覆盖：`GATEWAY_NS` / `GATEWAY_NAME`。

## 验证

```bash
# 节点 Ready（首次安装 1-3 分钟）
kubectl get node

# Cilium 状态：KubeProxyReplacement 应为 True
kubectl -n kube-system exec ds/cilium -- cilium status | grep -E "KubeProxyReplacement|Routing|Masquerading|Hubble"

# kube-proxy 确实不在
ss -ltn | grep 10249 || echo "kube-proxy 已关闭"

# --lb 时：池与宣告
kubectl get ciliumloadbalancerippools.cilium.io
kubectl get lease -n kube-system | grep l2announce
kubectl -n kube-system exec ds/cilium -- cilium-dbg bpf lb list | grep 192.168.5.250

# --ui 时：UI 与路由
kubectl -n kube-system get svc hubble-ui
kubectl -n kube-system get httproute hubble-ui
kubectl port-forward -n kube-system svc/hubble-ui 12000:80   # 临时直连 http://localhost:12000
```

LoadBalancer 生效的判定顺序：Service 有 EXTERNAL-IP → 池 `IPS AVAILABLE` 递减 →
`l2announce` lease 有节点名 → BPF 转发表里有 VIP → EndpointSlice 有后端。

## 清理

```bash
kubectl delete -f lb-ipam.yaml            # 仅 --lb 时
kubectl delete -f httproute-ui.yaml       # 仅 --ui 时
helm uninstall cilium -n kube-system
rm -f /etc/cni/net.d/*cilium*
# Cilium 的 BPF 状态建议重启节点清理
```

## 故障排查

| 现象 | 可能原因 | 解决 |
|------|---------|------|
| 节点一直 NotReady | CNI 未初始化 | `kubectl -n kube-system logs ds/cilium` |
| helm 卡在 --wait 超时 | 镜像拉取慢/失败 | `crictl pull quay.io/cilium/cilium:v1.20.4`；zot 冷缓存首次很慢，可先预热 |
| LoadBalancer 的 EXTERNAL-IP 一直 pending | 没装 LB 实现（默认就是这种状态） | 装 MetalLB，或 `install.sh --lb` |
| `EXTERNAL-IP` 有了但局域网不通 | ① values 没开 `l2announcements.enabled`（最常见） ② 策略里网卡名不匹配 | ① `cilium-dbg config get enable-l2-announcements` 应为 true，否则带 `--lb` 重跑 ② 检查 `CiliumL2AnnouncementPolicy.spec.interfaces` |
| Service 访问异常 | kube-proxy 没关干净 | `ss -ltn \| grep 10249`，确认 `disable-kube-proxy: true` |
| `hubble.demo.internal` 打不开 | Envoy Gateway 未装 / HTTPRoute 未 Accepted | `kubectl -n kube-system get httproute hubble-ui -o yaml` 看 status |
| 节点 IP 变更后 cilium 起不来 | `k8sServiceHost` 还是旧 IP | 改 values.yaml 后重新 `helm upgrade` |
