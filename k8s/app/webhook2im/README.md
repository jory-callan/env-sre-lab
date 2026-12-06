# webhook2im

接收 Webhook 事件并转发到即时通讯工具（飞书/钉钉/企业微信）。本地 chart `chart/`（`0.1.0` / app `0.1.0`）。

## 部署

```bash
bash install.sh
```

脚本会：装 chart 到 `app-webhook2im` → 由 chart 生成 `HTTPRoute` 挂到现有 `infra-gateway/gw` → 应用 `manifests/` 中的 HTTP→HTTPS 301 跳转。

## 访问

| 方式 | 地址 |
|---|---|
| 域名 | `https://webhook2im.demo.internal`（依赖 Envoy Gateway） |
| 集群内 | `webhook2im.app-webhook2im.svc.cluster.local:80` |

## 路由

| 路径 | 用途 |
|---|---|
| /alertmanager | AlertManager 告警通知 → 飞书 |
| /health | 健康检查 |

## 配置

应用通过 ConfigMap 挂载 `config.yaml`（`/app/config.yaml`），路由表与输出目标都在 [values.yaml](file:///Users/czw/mygithub/public-repo/env-sre-lab/k8s/app/webhook2im/values.yaml) 的 `config.data` 中，改完重新执行 `bash install.sh` 即可。

当前路由：`/alertmanager` → 飞书文本消息（`feishu-text`）。飞书 webhook URL 也在 `config.data` 内。

## 测试

```bash
curl -k https://webhook2im.demo.internal/health

curl -k -X POST https://webhook2im.demo.internal/alertmanager \
  -H "Content-Type: application/json" \
  -d '{"status":"firing","alerts":[{"labels":{"alertname":"CPU高","severity":"critical"},"annotations":{"description":"CPU 超过 90%"},"startsAt":"2026-01-01T00:00:00Z"}]}'
```

## 验证

```bash
kubectl -n app-webhook2im get pods
kubectl -n app-webhook2im get httproute
curl -s -o /dev/null -w '%{http_code} %{redirect_url}\n' -H 'Host: webhook2im.demo.internal' http://192.168.5.250/health
curl -sk --resolve webhook2im.demo.internal:443:192.168.5.250 https://webhook2im.demo.internal/health
```

## 注意

- 域名、Gateway 引用都在 `values.yaml` 的 `gateway` 段，切换网关只改这里，不需要 Ingress。
- 默认 1 副本并开启反亲和；需要 HA 时调 `replicaCount` 并启用 `pdb`。

## 卸载

```bash
bash uninstall.sh        # 交互确认
FORCE=1 bash uninstall.sh
```
