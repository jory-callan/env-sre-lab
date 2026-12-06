# Kite

开源 Kubernetes 多集群控制台（观测 / 运维 / RBAC / AI 排障）。chart `kite 0.17.0` / app `v0.17.0`，来源 `oci://ghcr.io/kite-org/charts/kite`。

## 部署

```bash
bash install.sh
```

脚本会：装 chart 到 `app-kite` → 创建 sqlite PVC → 由 chart 生成 `HTTPRoute` 挂到现有 `infra-gateway/gw` → 应用 `manifests/` 中的 HTTP→HTTPS 301 跳转。

## 访问

| 方式 | 地址 |
|---|---|
| 域名 | `https://kite.demo.internal`（依赖 Envoy Gateway） |
| 临时调试 | `kubectl -n app-kite port-forward svc/kite 8080:8080` |

首次打开直接用内置超级管理员登录（见下节），连接集群时选 `in-cluster`（Kite 自身所在集群）。

## 账号与登录

使用 chart 内置超级管理员，**不开启匿名访问**：

```yaml
anonymousUserEnabled: false   # 匿名会跳过登录界面，且匿名用户是 full-admin

config:
  enabled: true
  superUser:
    username: admin
    password: admin123
```

- `config.superUser` 的账号在首次启动时创建，**每次 Pod 重启会按 values 同步密码**，因此改密码只需改 values 再 upgrade。
- 启动日志出现 `Applied super user "admin" from config file` 即表示生效。

### 修改密码

```bash
# 1. 改 values.yaml 的 config.superUser.password
# 2. 重新部署
helm upgrade --install kite ./kite-0.17.0.tgz -n app-kite -f values.yaml --wait --timeout 5m
# 3. 确认
kubectl -n app-kite logs deploy/kite --tail=20 | grep "Applied super user"
```

### 风险与后续方案

- `admin123` 以**明文**存在于 `values.yaml` 和 Secret `kite-config` 中，仅适合内网实验，不要带到生产。
- 正规化时二选一：
  - 用 `extraEnvs` 从外部 Secret 注入密码，config 支持 `${ENV_VAR}` 占位符，values 里不落明文；
  - 或接入 OAuth / LDAP，关闭本地超级管理员。
- 开启 `config.enabled` 后，UI 中由配置文件管理的部分（superUser 等）变为**只读**，其余设置仍可在页面修改。

## 验证

```bash
kubectl -n app-kite get pods,pvc
kubectl -n app-kite get httproute
curl -sk --resolve kite.demo.internal:443:192.168.5.250 https://kite.demo.internal -o /dev/null -w '%{http_code}\n'
```

## 注意

- 必须用 `https://kite.demo.internal` 访问：`host` 为 https 时 Kite 签发的 `auth_token` 带 `Secure` 属性，http 下浏览器会丢弃 Cookie，表现为登录后仍停在登录页；`manifests/httproute-redirect.yaml` 已把 80 端口 301 到 https。
- chart 默认给 ServiceAccount 绑定 cluster-admin 级 ClusterRole（支持多集群管理），正式使用前需收紧。
- `values.yaml` 里的 `encryptKey` 是固定实验值，换成随机密钥；`host` 与实际访问域名保持一致，否则 OAuth 回调会错。
- 数据是 sqlite，落在 PVC 的 `/data/kite.db`；删 namespace 会丢数据。

## 卸载

```bash
helm uninstall kite -n app-kite
kubectl delete ns app-kite    # 会删除 PVC 与其中的 sqlite 数据
```
