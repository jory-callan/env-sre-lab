# cert-manager — Kubernetes 证书生命周期管理

cert-manager 自动签发和续期 TLS 证书，为 Ingress 提供 HTTPS 支持。
本模块内置内网 PKI：自签根 CA + 泛域名证书 `*.demo.internal`。

## 架构

```
selfsigned-bootstrap (ClusterIssuer)
        │ 签发
        ▼
internal-root-ca (Certificate, 10y)
        │ Secret: internal-root-ca-secret
        ▼
internal-ca (ClusterIssuer, ca 类型)
        │ 供 Ingress / Certificate 引用
        ├── wildcard-demo-internal  → Secret: wildcard-demo-internal-tls (*.demo.internal, 90d)
        └── 应用按需自动签发 (annotation)
```

## 资源命名

| Kind | metadata.name | 作用 | 生命周期 |
|------|---------------|------|----------|
| ClusterIssuer | selfsigned-bootstrap | 引导签 root CA | 永久 |
| Certificate | internal-root-ca | root CA 证书 | 10 年 |
| Secret | internal-root-ca-secret | root CA 私钥+证书 | 跟随 |
| ClusterIssuer | internal-ca | 用 root 签叶子 | 永久 |
| Certificate | wildcard-demo-internal | `*.demo.internal` | 90 天 |
| Secret | wildcard-demo-internal-tls | 泛域名证书 | 跟随 |

## 前置条件

- [x] kubectl 连接正常
- [x] Helm 可用

## 部署

```bash
bash k8s/infra/cert-manager/install.sh
```

脚本会安装 chart、应用 ResourceQuota、创建 CA 链与泛域名证书，并等待 Certificate Ready。

### 验证

```bash
kubectl -n cert-manager get pods
kubectl get crd | grep cert-manager
kubectl get clusterissuer
kubectl -n cert-manager get certificate
kubectl -n cert-manager describe certificate wildcard-demo-internal

# 校验证书内容
kubectl -n cert-manager get secret wildcard-demo-internal-tls \
  -o jsonpath='{.data.tls\.crt}' | base64 -d | openssl x509 -noout -subject -issuer -dates -ext subjectAltName
```

## Ingress TLS 集成

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: my-app
  annotations:
    cert-manager.io/cluster-issuer: "internal-ca"
spec:
  ingressClassName: nginx
  tls:
    - hosts:
        - my-app.demo.internal
      secretName: my-app-tls        # cert-manager 自动创建
  rules:
    - host: my-app.demo.internal
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: my-app
                port:
                  number: 80
```

也可以直接把 `wildcard-demo-internal-tls` 挂到 Ingress/Gateway（需在同一 namespace，或使用 Reflector 等工具同步 Secret）。

## Gateway API 集成

本模块通过 `values.yaml` 的 `config.enableGatewayAPI: true` 开启 Gateway API 支持。
Gateway 只需加注解，cert-manager 会按 TLS listener 的 `certificateRefs` 自动签发并续期：

```yaml
apiVersion: gateway.networking.k8s.io/v1
kind: Gateway
metadata:
  name: gw
  namespace: infra-gateway
  annotations:
    cert-manager.io/cluster-issuer: internal-ca
spec:
  listeners:
    - name: https
      protocol: HTTPS
      port: 443
      hostname: "*.demo.internal"
      tls:
        mode: Terminate
        certificateRefs:
          - group: ""
            kind: Secret
            name: gw-tls      # cert-manager 自动创建
```

## 监控

两个方案**互斥**，都依赖集群已安装 Prometheus Operator（CRD `servicemonitors.monitoring.coreos.com`）。**优先使用官方方案。**

### 方案一（首选，官方）：chart 原生 ServiceMonitor

在 `values.yaml` 中开启，由 Helm 随 chart 一起管理：

```yaml
prometheus:
  servicemonitor:
    enabled: true
    interval: 30s
    scrapeTimeout: 10s
```

`install.sh` 会自动检测 CRD：存在则通过 `--set prometheus.servicemonitor.enabled=true` 开启；不存在则跳过并给出提示，不影响 cert-manager 本体。

优点：覆盖 controller / cainjector / webhook 三个组件，使用 Pod 端口名 `http-metrics` 抓取，不依赖 Service 端口命名，chart 升级不会错位。

### 方案二（备选，手工）：`service-monitor.yaml`

仅在需要自行改名、加标签、做 relabeling 且不想改 chart value 时使用：

```bash
kubectl apply -f service-monitor.yaml
```

注意：
- 开启方案一后**不要再 apply 本文件**，否则同一份指标会被采集两次；
- 本文件按 `app.kubernetes.io/name=cert-manager` 只覆盖 controller，cainjector/webhook 指标需自行扩展 selector。

### 没有 Prometheus Operator CRD 时

两个方案都无法创建（`no matches for kind "ServiceMonitor"`）。此时脚本会自动跳过监控，`cert-manager` 本体安装不受影响；等 `monitoring` 模块装好后再重跑 `install.sh` 即可。

## 客户端信任根 CA

```bash
kubectl -n cert-manager get secret internal-root-ca-secret \
  -o jsonpath='{.data.ca\.crt}' | base64 -d > demo.internal-root-ca.crt
# macOS
sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain demo.internal-root-ca.crt
# Linux
sudo cp demo.internal-root-ca.crt /usr/local/share/ca-certificates/ && sudo update-ca-certificates
```

## DNS

所有 `*.demo.internal` 解析到 ingress-nginx 的 MetalLB VIP（或 Envoy Gateway 的 Gateway IP）。

## 注意事项

1. **泛域名不覆盖裸域** — `*.demo.internal` 不含 `demo.internal`，本模块已在 SAN 中同时加入。
2. **CA 私钥安全** — `internal-root-ca-secret` 泄漏等于整个内网 TLS 失效，控制 RBAC 与备份策略。
3. **证书自动续期** — 叶子证书 90 天、到期前 30 天续期；root CA 10 年。
4. **ClusterIssuer 的 ca Secret 必须位于 cert-manager namespace** — 这是 cluster resource namespace 的约定。
5. **不要在公网暴露 internal-ca** — 自建 CA 不受浏览器信任，仅用于内网。

## 清理

```bash
bash k8s/infra/cert-manager/uninstall.sh   # 如存在
helm uninstall cert-manager -n cert-manager
kubectl delete namespace cert-manager
kubectl get crd | grep cert-manager | awk '{print $1}' | xargs kubectl delete crd
```

## 故障排查

| 现象 | 可能原因 | 解决 |
|------|---------|------|
| Certificate Ready=False | 引用的 Issuer 不存在或 CA Secret 缺失 | `kubectl -n cert-manager describe certificate <name>` |
| Secret 未生成 | 签发失败 | `kubectl -n cert-manager describe certificaterequest` |
| 浏览器证书告警 | 客户端未信任 root CA | 导入 `internal-root-ca-secret` 的 `ca.crt` |
| Pod 一直 Pending | ResourceQuota / LimitRange 限制 | `kubectl -n cert-manager describe quota,limitrange` |
