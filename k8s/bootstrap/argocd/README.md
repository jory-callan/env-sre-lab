# Argo CD

GitOps 控制面，安装到 `infra-argocd`。chart `argo-cd 10.11.1` / app `v3.5.6`。

## 部署

```bash
bash install.sh
```

## 访问

| 方式 | 地址 |
|---|---|
| NodePort | `http://192.168.5.147:30800` |
| 域名 | `http://argocd.shared.internal`（依赖 Envoy Gateway） |

初始账号 `admin`，密码：

```bash
kubectl -n infra-argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
```

## 验证

```bash
kubectl -n infra-argocd get pods
curl -s -o /dev/null -w '%{http_code}\n' http://192.168.5.147:30800
```

## 卸载

```bash
helm uninstall argocd -n infra-argocd
kubectl delete ns infra-argocd
```
