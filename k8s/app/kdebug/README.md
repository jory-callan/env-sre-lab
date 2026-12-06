# kdebug

K8s HTTP 调试 Pod，基于 Echo 框架，回显请求并返回 `pong` 健康检查。本地 chart `chart/`（`0.1.0` / app `v1.0.2`）。

## 部署

```bash
bash install.sh
```

脚本会：装 chart 到 `app-kdebug` → 由 chart 生成 `HTTPRoute` 挂到现有 `infra-gateway/gw` → 应用 `manifests/` 中的 HTTP→HTTPS 301 跳转。

## 访问

| 方式 | 地址 |
|---|---|
| 域名 | `https://kdebug.demo.internal`（依赖 Envoy Gateway） |
| NodePort | `http://<node-ip>:30302/ping` |
| 集群内 | `kdebug.app-kdebug.svc.cluster.local:80` |

## API

| 路径 | 方法 | 说明 |
|---|---|---|
| /ping | GET | 健康检查，返回 `pong` |
| / | GET/POST | Echo 回显请求信息 |

## 配置

- 默认 2 副本，HPA 在 CPU > 70% 时扩到 5 副本；PDB 保证至少 1 副本可用。
- `resourceQuota` 对本命名空间生效（requests/limits 与 LimitRange 默认值）。
- 域名、Gateway 引用都在 [values.yaml](file:///Users/czw/mygithub/public-repo/env-sre-lab/k8s/app/kdebug/values.yaml) 的 `gateway` 段，切换网关只改这里，不需要 Ingress。

## 验证

```bash
kubectl -n app-kdebug get pods,hpa,pdb
kubectl -n app-kdebug get httproute
curl -s -o /dev/null -w '%{http_code} %{redirect_url}\n' -H 'Host: kdebug.demo.internal' http://192.168.5.250/ping
curl -sk --resolve kdebug.demo.internal:443:192.168.5.250 https://kdebug.demo.internal/ping
```

## 注意

- 无认证，仅限内部网络使用。
- chart 中不再使用 Ingress，统一走 Gateway API（`*.demo.internal`）。

## 卸载

```bash
bash uninstall.sh        # 交互确认
FORCE=1 bash uninstall.sh
```
