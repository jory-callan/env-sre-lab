# zot OCI registry

自托管 OCI 仓库，外部地址：`https://zot.svc.internal`。
配置文件 `config.json`、`htpasswd` 以本仓库为准（容器只读挂载），
数据目录 `zot-data` 从宿主机挂载。

## 部署

```bash
# 本地试跑：数据落在本目录 zot-data/（ROOT_DIR=.）
docker compose up -d

# vm-svc 正式部署：复用 /data/zot/zot-data
# 在 .env 里设置 ROOT_DIR=/data/zot
docker compose up -d
```

- 管理页 / UI：`https://zot.svc.internal/`（反向代理到本机 5000）
- OCI API：`https://zot.svc.internal/v2/`
- 健康检查：`GET /readyz`（200 即正常）

## 配置说明

- `config.json` 中 `storage.rootDirectory` 与 `auth.htpasswd.path` 是相对
  路径，容器 `working_dir` 固定为 `/data/zot`，因此不要单独改挂载路径。
- 上游同步在 `extensions.sync.registries`，按前缀落到 `/docker`、`/k8s`
  等子路径；`gcTimeWindow` 指定 GC 只在凌晨执行。
- 备份必须整目录拷贝 `zot-data`（`meta.db` / `cache.db` 是索引，漏拷会丢）。

## 敏感信息（重要）

- `htpasswd` 是账号密码文件，当前默认 `admin` / `admin`。
  **部署前务必修改**（bcrypt 格式）：

  ```bash
  # apache2-utils / httpd-tools 提供 htpasswd 命令
  htpasswd -nbB admin '新密码' > htpasswd
  ```

- `config.json` 本身不含密钥，但 `accessControl` 中的用户（ci / dev /
  admin）必须与 `htpasswd` 中的账号对应，否则权限不生效。
- 仓库里保留的是从现网复制的配置，推送到公共仓库前请检查 `htpasswd`。
