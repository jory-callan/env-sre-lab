# Harbor

镜像仓库，内置 PostgreSQL 与 Redis，NodePort 30082。chart `harbor 1.19.4` / app `v2.15.4`。

## 部署

```bash
bash install.sh                              # 管理员密码默认 Admin123
HARBOR_ADMIN_PASSWORD=Abc1234 bash install.sh
```

脚本会：创建 `infra-harbor` → 写 `harbor-admin` Secret → 装 chart → 建 HTTPRoute。

## 访问

| 方式 | 地址 |
|---|---|
| NodePort | `http://192.168.5.147:30082` |
| 域名 | `http://harbor.shared.internal`（依赖 Envoy Gateway） |

账号 `admin`。推送镜像前需在集群 `registries.yaml` 里把 `192.168.5.147:30082` 加为 insecure registry。

## 验证

```bash
curl -s -o /dev/null -w '%{http_code}\n' http://192.168.5.147:30082/api/v2.0/systeminfo
```

## 卸载

```bash
helm uninstall harbor -n infra-harbor
kubectl delete ns infra-harbor    # 注意：会删除 PVC（镜像数据）
```

`persistence.resourcePolicy: keep` 会让 helm uninstall 保留 PVC，只有删 namespace 才会真正清理磁盘数据。
