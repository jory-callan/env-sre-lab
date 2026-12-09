# Gitea Runner

Gitea Actions runner，使用 `-dind` 镜像自带 Docker 守护进程，与 Gitea 分开部署。

## 部署

```bash
# 1. 先在 Gitea 获取注册 token（见下）
# 2. 把 token 写入 .env 的 GITEA_RUNNER_REGISTRATION_TOKEN
docker compose up -d
docker compose logs -f gitea-runner   # 首次启动会自动注册
```

同机部署时 `GITEA_INSTANCE_URL=http://gitea:3000`（走 net-shared，不依赖
HTTPS）；跨机部署改为 `https://gitea.svc.internal`。

也可在上级目录执行 `./bootstrap.sh`，它会启动 gitea、创建管理员、生成
注册 token 写入本目录 `.env` 并启动 runner。

注册成功后 runner 默认带 `ubuntu-latest`、`ubuntu-22.04/24.04/26.04`
标签。验证是否在线：管理后台 Runners 页面，或

```bash
curl -u admin:<password> \
  https://gitea.svc.internal/api/v1/admin/actions/runners
```

## 获取注册 token

注册 token 由 Gitea 生成，**不需要自己随机生成**。按用途分三级：

| 级别 | 入口 | 适用 |
|---|---|---|
| 系统级 | 管理后台 `Site Administration -> Actions -> Runners -> Create new runner` | 全站共享 runner（推荐） |
| 组织级 | 组织 `Settings -> Actions -> Runners -> Create new runner` | 仅该组织仓库 |
| 仓库级 | 仓库 `Settings -> Actions -> Runners -> Create new runner` | 仅单个仓库 |

API 方式（需管理员/组织/仓库权限的 access token）：

```bash
# 系统级
curl -X POST -H "Authorization: token <ACCESS_TOKEN>" \
  https://gitea.svc.internal/api/v1/admin/actions/runners/registration-token

# 组织级 / 仓库级
curl -X POST -H "Authorization: token <ACCESS_TOKEN>" \
  https://gitea.svc.internal/api/v1/orgs/<org>/actions/runners/registration-token
curl -X POST -H "Authorization: token <ACCESS_TOKEN>" \
  https://gitea.svc.internal/api/v1/repos/<owner>/<repo>/actions/runners/registration-token
```

同机也可直接用 Gitea CLI 生成系统级 token：

```bash
docker exec -u git gitea gitea actions generate-runner-token
```

返回值里的 `token` 填进 `.env`。注册成功后 `.runner` 文件保存在
`${ROOT_DIR}/runner/`，之后可从 `.env` 删除 token（不影响已注册 runner）。

## 数据与注意

- 注册信息：`${ROOT_DIR}/runner`（丢失会注册成新 runner）
- Job 镜像缓存：`${ROOT_DIR}/runner-docker`
- 容器使用 `privileged: true`（dind 必需），仅用于可信仓库
- 默认 labels 走 `gitea/runner-images`；私有/离线环境需自行预拉镜像
- 不要提交带真实 token 的 `.env` 到公共仓库

## 常见坑（实测）

- **dind 不走宿主机的 registry mirror**：宿主机能拉的镜像，runner 内不一定能拉。
  离线/内网先用 `docker save <img> | docker exec -i gitea-runner docker load`
  预载，例如 `alpine:3.20` 和作业镜像 `gitea/runner-images:ubuntu-latest`。
- **HTTP registry 要显式放行**：[runner-daemon.json](runner-daemon.json) 挂到容器
  `/etc/docker/daemon.json`，里面维护 `insecure-registries`，否则 push 会失败。
- **host 标签**：`host:host` 的步骤直接跑在 runner 容器内（root，无隔离），
  只适合可信仓库；`ubuntu-latest` 需要能拉到作业镜像。
- 日志里偶见 `healthcheck failed ... only one connection allowed`，是 dind
  containerd 的噪声，任务仍会正常完成（以 Gitea 的 run 状态为准）。

## 实测流程（可作为冒烟测试）

用仓库 `testadmin/ci-test` 的 `.gitea/workflows/build.yml`：`runs-on: host`，
基于 `alpine:3.20` 构建并推送到 `192.168.5.9:5000/myimage/test:1.0`，
Gitea run 状态 success，zot `tags/list` 能看到 `1.0`。
