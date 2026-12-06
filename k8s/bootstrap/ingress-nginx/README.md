# ingress-nginx — Kubernetes Ingress Controller

ingress-nginx 是 Kubernetes 官方维护的 Ingress Controller，将外部 HTTP/HTTPS 流量路由到集群内 Service。

## 架构

|```
域名 (*.demo.internal)
        │ DNS
        ▼
LoadBalancer IP (MetalLB 分配)     ← 入口单点（L2 模式）
        │
        ▼
ingress-nginx-controller (Service)
  externalTrafficPolicy: Local
        │
        ├── k3s-server-1 ──▶ DaemonSet Pod (本地处理)
        ├── k3s-server-2 ──▶ DaemonSet Pod (本地处理)
        └── k3s-server-3 ──▶ DaemonSet Pod (本地处理)

NodePort 30080/30443 也可直接访问任意节点 IP
```

## 前置条件

- [x] Cilium 网络已就绪
- [x] MetalLB 已安装并配置 IP 池
- [x] Helm 和 kubectl 可用

## 部署

```bash
ssh k3s-server-1
bash /root/bootstrap/install.sh ingress-nginx
```

### 获取 LoadBalancer IP

```bash
kubectl -n ingress-nginx get svc ingress-nginx-controller
# 输出示例:
# NAME                       TYPE           CLUSTER-IP    EXTERNAL-IP
# ingress-nginx-controller   LoadBalancer   10.43.x.x     192.168.5.200
```

将 `*.demo.internal` 的 DNS 指向该 `EXTERNAL-IP`。

## 配置说明

| 参数 | 默认值 | 说明 |
|------|--------|------|
| controller.kind | DaemonSet | 每 Node 运行 Ingress pod，零丢包 + NodePort 任意节点可用 |
| controller.service.type | LoadBalancer | 通过 MetalLB 获取外部 IP（NodePort 30080/30443） |
| metrics.enabled | true | 暴露 Prometheus 指标 |
| compute-full-forwarded-for | true | 保留真实客户端 IP |
| proxy-body-size | 100m | 允许 100MB 请求体（大文件上传） |
| worker-processes | auto | 按 CPU 自动调整 Worker 数量 |

## 验证

```bash
# 检查 ingress-nginx pod
kubectl -n ingress-nginx get pods

# 检查分配的 External IP
kubectl -n ingress-nginx get svc ingress-nginx-controller

# 部署测试应用验证（配置文件在同级目录）
kubectl apply -f test-echo.yaml

# 测试（假设 EXTERNAL-IP 为 192.168.5.205）
curl -H "Host: echo.demo.internal" http://192.168.5.205
# 应返回 nginx 欢迎页

# 清理测试
kubectl delete -f test-echo.yaml
```

## 清理

```bash
# 卸载 ingress-nginx
helm uninstall ingress-nginx -n ingress-nginx

# 清理命名空间
kubectl delete namespace ingress-nginx

# 清理测试资源
kubectl delete ingress test-echo
kubectl delete svc echo
kubectl delete deploy echo
```

## 注意事项

1. **MetalLB 必须先安装** — ingress-nginx 依赖 LoadBalancer IP
2. **DNS 配置** — 使用 `*.demo.internal` 通配符域名，在 router 上做 DNS 解析指向 MetalLB IP
3. **Proxy Protocol** — 当前架构不需要（MetalLB L2 直接转发，中间无 L4 反代）
4. **SSL/TLS 终止** — 推荐在 nginx 层配置证书，用 cert-manager 自动管理
5. **保留真实客户端 IP** — 已启用 `compute-full-forwarded-for` + `use-forwarded-headers`，配合 `externalTrafficPolicy: Local` 可获得真实源 IP
6. **DaemonSet 优势** — 每 Node 都有 Ingress pod，MetalLB L2 leader 切换时零丢包；任意节点 NodePort 30080/30443 均可访问服务，不依赖 LB

## SSL Redirect 说明

ingress-nginx **默认**行为：当 Ingress 配置了 `tls` 字段时，访问 HTTP 会被自动 301 重定向到 HTTPS。这是由 `ssl-redirect` 配置控制的。

### 按 Ingress 控制

在每个 Ingress 的 `annotations` 中设置：

```yaml
# HTTP + HTTPS 双栈（不重定向，HTTP 和 HTTPS 都正常服务）
nginx.ingress.kubernetes.io/ssl-redirect: "false"

# 仅 HTTPS（缺省行为，HTTP → 301 → HTTPS）
# 不设置该 annotation，或设为 "true"
```

### 全局控制

> ⚠️ 当前集群未启用全局配置，保持 per-Ingress 控制粒度。

全局修改需在 Helm values 中添加：

```yaml
controller:
  config:
    ssl-redirect: "false"   # 全局关闭 HTTP→HTTPS 重定向
```

### 判断依据

| 场景 | 配置方式 | 推荐 |
|------|---------|------|
| 所有 Ingress 都要 HTTP+HTTPS | 全局 `ssl-redirect: false` | ❌ 不够灵活 |
| 特定 Ingress 需要 HTTP+HTTPS | annotation `ssl-redirect: "false"` | ✅ 推荐 |
| 特定 Ingress 需要仅 HTTPS | 不加 annotation（默认行为） | ✅ 推荐 |

## 故障排查

| 现象 | 可能原因 | 解决 |
|------|---------|------|
| EXTERNAL-IP 一直 Pending | MetalLB 未安装或 IP 池耗尽 | 检查 MetalLB 配置 |
| curl 返回 503 | Ingress 后端 Service 不存在或 Pod 不健康 | `kubectl describe ingress` |
| 504 Gateway Timeout | 上游响应超时 | 增加 `proxy-read-timeout` / `proxy-send-timeout` |
| 客户端 IP 全是 Cluster IP | externalTrafficPolicy 默认为 Cluster | 修改 Service 的 `externalTrafficPolicy: Local` |
| 日志不记录访问 | access-log 未启用 | 添加 `controller.config.log-format-upstream` |
| nginx 配置重载失败 | `log-format-upstream` 包含无效变量 | 检查 `values.yaml` 中的变量名，注意 `$upstream_session_time` 不可用 |
## 增强日志格式

ingress-nginx 默认的访问日志格式只包含基础字段。本配置启用了增强格式，提取了 `request_time`、`upstream_*`、`ssl_*`、`pipe` 等排障核心字段，配合 Fluent Bit 的 `ingress-nginx` parser 可自动解析为结构化字段。

配置在 `values.yaml` 中：

```yaml
controller:
  config:
    log-format-upstream: >
      $remote_addr - $remote_user [$time_local] "$request"
      $status $body_bytes_sent "$http_referer"
      "$http_user_agent" "$http_x_forwarded_for"
      rt=$request_time uct="$upstream_connect_time" uht="$upstream_header_time" urt="$upstream_response_time"
      us="$upstream_status" uaddr="$upstream_addr"
      host="$host" uri="$uri" args="$args"
      scheme="$scheme" server_protocol="$server_protocol"
      http_x_forwarded_proto="$http_x_forwarded_proto"
      ssl_protocol="$ssl_protocol" ssl_cipher="$ssl_cipher"
      pipe="$pipe"
```

在 VictoriaLogs 中查询示例：

```logs
# 查询 5xx 错误
{kubernetes.namespace_name="ingress-nginx", status="500"}

# 查询慢请求（> 1s）
{kubernetes.namespace_name="ingress-nginx"} | where request_time > 1

# 按 SSL 协议版本统计
{kubernetes.namespace_name="ingress-nginx"} | stats by (ssl_protocol) count()
```

**注意：** `$upstream_session_time` 不是 nginx 内置变量，不要加到日志格式中，否则 nginx 配置重载会失败。

## 文件

| 文件 | 说明 |
|------|------|
| `ingress-nginx-4.15.1.tgz` | Helm chart (ingress-nginx 1.15.1) |
| `values.yaml` | Helm values — 增强日志格式 + config 参数 |
| `install.sh` | 安装/升级脚本 |
| `test-echo.yaml` | 测试应用 |
| `README.md` | 本文件 |
