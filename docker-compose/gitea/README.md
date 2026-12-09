# Gitea

自托管 Git 服务，SQLite 存储，内置 SSH。外部地址：`https://gitea.svc.internal`。

## 部署

```bash
# 本地试跑：数据落在本目录 gitea/ 下（ROOT_DIR=.）
docker compose up -d

# vm-svc 正式部署：复用 /data/gitea 里的现有数据
# 在 .env 里设置 ROOT_DIR=/data
docker compose up -d
```

## 端口与反向代理

| 宿主端口 | 用途 |
|---|---|
| 3000 | Web UI + HTTP Git |
| 2222 | SSH Git（容器内 22；宿主 22 已被 sshd 占用） |

`https://gitea.svc.internal` 由 TLS 反向代理转发到 `:3000`，需支持
websocket、`X-Forwarded-Proto: https`，并调大上传大小限制。
域名/URL/SSH 端口在 [conf/app.ini](conf/app.ini) 中维护
（`DOMAIN` / `ROOT_URL` / `SSH_PORT`）。

**登录循环**：浏览器访问地址必须与 `ROOT_URL` 的协议+域名+端口完全一致。
用 `http://IP:3000` 直连而 `ROOT_URL` 是 https 域名时，登录成功后 cookie
因域/Secure 标记不匹配不会被带回，就会无限跳回登录页。直连测试时把
`ROOT_URL` 临时改成实际访问地址即可；走域名时确保反代传
`X-Forwarded-Proto: https`。

SSH 由镜像自带的 OpenSSH 提供（监听容器 22），**不要**在 app.ini 打开
`START_SSH_SERVER`，否则会与镜像 sshd 抢占 22 端口导致 Gitea 退出。

## 配置与数据

- 配置：[conf/app.ini](conf/app.ini)，只读挂载到容器
  `/data/gitea/custom/conf/app.ini`
- 容器设置了 `GITEA_WORK_DIR=/data/gitea` 和
  `GITEA_CUSTOM=/data/gitea/custom`（镜像默认 CustomPath 是 `/data/gitea`，
  不改会找不到 `custom/conf/app.ini`）
- 数据：`${ROOT_DIR}/gitea/data`（SQLite、仓库、LFS、附件、actions）
- 日志：`${ROOT_DIR}/gitea/log`

## 敏感信息（重要）

`conf/app.ini` 中的 `SECRET_KEY`、`INTERNAL_TOKEN`、`LFS_JWT_SECRET`、
`[oauth2] JWT_SECRET` 是从旧实例复制来的真实密钥，已随仓库入库：

- **迁移现有数据时不要改**，否则登录态、LFS、token 会失效。
- **全新部署时全部替换**为随机值（32 字节）：

  ```bash
  openssl rand -base64 32
  # 或 openssl rand -hex 32
  ```

- `LFS_JWT_SECRET` / `JWT_SECRET` 用上面的值直接替换；`INTERNAL_TOKEN`
  建议用 `openssl rand -base64 32` 生成。
- SQLite 数据库里没有默认账号。官方镜像**不支持**用环境变量注入管理员
  （entrypoint 只处理配置），只能启动后用 CLI 创建，或装好向导时在网页创建：

  ```bash
  docker exec -u git gitea gitea admin user create \
    --admin --username admin --password '<强密码>' --email admin@local
  ```

  想一步到位（zot + gitea + admin + runner）可执行上级目录的
  [bootstrap.sh](../bootstrap.sh)，密码为空时会自动生成并写入 `.env`。
  注意：若 admin 已存在，脚本只跳过创建、**不会改密码**。

`.env` 只有端口配置，不含密钥。

## 备份 / 升级

备份整个 `${ROOT_DIR}/gitea` 目录。镜像版本由 `.env` 的
`GITEA_IMAGE_TAG` 控制：

- 现网数据是 1.26.4，迁移时先把 `GITEA_IMAGE_TAG` 设为 `1.26.4` 验证，
  再改回 `28.4.0` 启动升级（会自动迁移数据库，先备份）。
- 若当前镜像源缺层导致拉取失败，先在能用的源上 `docker pull` 对应版本
  再 `docker tag`，或切换 registry mirror。
