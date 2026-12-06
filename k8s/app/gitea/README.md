# Gitea

自建 Git 服务，含 PostgreSQL 与 Valkey。chart `gitea 12.7.0` / app `1.27.0-rootless`。

## 部署

```bash
bash install.sh
```

## 访问

| 方式 | 地址 |
|---|---|
| NodePort | `http://192.168.5.147:30080` |
| SSH | `ssh -p 30022 git@192.168.5.147` |
| 域名 | `http://gitea.shared.internal`（依赖 Envoy Gateway） |

账号 `admin` / `admin123`。仓库根目录 `/data/git/repositories`。

## 验证

```bash
kubectl -n infra-gitea get pods
curl -s -o /dev/null -w '%{http_code}\n' http://192.168.5.147:30080
```

## 卸载

```bash
helm uninstall gitea -n infra-gitea
kubectl delete ns infra-gitea      # 注意：会连同 PVC 一起删除（仓库数据）
```
