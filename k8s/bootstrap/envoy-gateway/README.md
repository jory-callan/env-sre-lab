# Envoy Gateway

Gateway API 的实现：控制面（`envoy-gateway-system`，官方默认 ns）+ 业务侧 `Gateway/gw`（`infra-gateway`，数据面默认也在控制面 ns）。

## 部署

```bash
bash install.sh
```

脚本会：装 chart → 创建 `Namespace/infra-gateway`、`GatewayClass/eg`、`EnvoyProxy/default`、`Gateway/gw`。

## 前置

- MetalLB 已就绪（`Gateway` 的 Service 是 LoadBalancer，需要 VIP）
- cert-manager 已安装并开启 Gateway API 集成（`config.enableGatewayAPI: true`），
  且存在 `ClusterIssuer/internal-ca`。`Gateway` 通过
  `cert-manager.io/cluster-issuer: internal-ca` 自动签发 `infra-gateway/gw-tls`。
- HTTPS listener 域名为 `*.demo.internal`

## 验证

```bash
kubectl -n envoy-gateway-system get pods
kubectl -n infra-gateway get gateway gw      # Programmed=True，ADDRESS 为 VIP
kubectl get svc -n envoy-gateway-system      # envoy-infra-gateway-gw-* 拿到 EXTERNAL-IP

# HTTPS 应返回 404/200（无路由时 404），证书由 internal-ca 签发
curl -k --resolve test.demo.internal:443:192.168.5.250 https://test.demo.internal/
```

## 客户端真实 IP

当前直连拓扑（MetalLB L2 → Envoy）已实测：

- `envoyService.externalTrafficPolicy: Local`，底层不做 SNAT，Envoy 看到的 TCP 源地址就是客户端真实 IP；
- Envoy 会把真实 IP **追加到 `X-Forwarded-For` 最右侧**，例如客户端伪造时得到
  `X-Forwarded-For: 1.2.3.4, 192.168.5.104`，后端必须取**最右侧**（或按可信跳数）解析；
- 默认不注入 `X-Real-IP`，应用不要依赖该头。

若以后在 Envoy 前面再加代理或云负载均衡：

- 七层代理：创建 `ClientTrafficPolicy`，设置
  `clientIPDetection.xForwardedFor.numTrustedHops: N`（N 为可信代理跳数），或用 `customHeader`；
- 四层且保留源 IP（如 NLB target=instance）：用 `clientIPDetection.directSourceIP`；
- 四层且不保留源 IP：让前置 LB 发送 PROXY protocol，并开启 `ClientTrafficPolicy.spec.enableProxyProtocol`。

不要盲目信任客户端传入的 `X-Forwarded-For`；未配置可信跳数时，只应采信最右侧一项。

### 多节点环境

当前 `replicas: 1` 只在单节点验证过。扩到多节点时，`externalTrafficPolicy: Local`
依然能保住源 IP，但前提是**承接 VIP 的节点上必须有 Envoy Pod**：MetalLB L2 只会从有本地
endpoint 的节点通告 VIP，否则该节点不会承接流量。两种做法：

1. **推荐：改用 DaemonSet**，每个节点一个 Envoy，节点故障时 VIP 自动切换到其他节点，
   源 IP 保真，无需额外组件。代价是每节点常驻资源，且 L2 同一时刻仍只有一个节点承接流量。

   ```yaml
   provider:
     kubernetes:
       envoyService:
         type: LoadBalancer
         externalTrafficPolicy: Local
       envoyDaemonSet:            # 替换 envoyDeployment
         container:
           image: docker.io/envoyproxy/envoy:v1.39.5
           resources:
             requests: { cpu: 50m, memory: 128Mi }
             limits:   { cpu: 500m, memory: 512Mi }
   ```

   `envoyDaemonSet` 与 `envoyDeployment` 二选一；切换后 controller 会删除旧 Deployment
   并创建 DaemonSet。控制面节点有 taint 时，需在 `envoyDaemonSet.pod.tolerations` 中容忍。

2. **保持 Deployment**：`replicas` 至少等于节点数，并用
   `topologySpreadConstraints` / `podAntiAffinity` 打散。改动更小，但要随节点数维护副本数。

如果需要多节点**同时分摊流量**，要把 MetalLB 改为 BGP 模式并配合路由器 ECMP；`Local`
策略不变。这属于吞吐/可用性升级，和客户端 IP 无关。

不要直接把 `externalTrafficPolicy` 改成 `Cluster` 而不做其他处理：那会 SNAT 成节点 IP，
客户端真实 IP 会丢失。

## 卸载

```bash
bash uninstall.sh
```
