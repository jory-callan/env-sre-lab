# ArgoCD 引导 (ansible/gitops-infra)

在 shared 节点（VM 110 / 192.168.5.10）安装 ArgoCD 并接入 `gitops-infra` 仓库。**只做引导，不装 k3s，不装业务应用**。

引导完成，集群健康后，就不再使用

## 执行位置

**本机执行，SSH 到 shared**（与 `ansible/pve`、`ansible/lb` 一致）。不在 shared 内部执行。

原因：Ansible 是控制节点模式；`kubectl`/`helm` 在 shared 上通过 SSH 调用，用 k3s 自带的 `/etc/rancher/k3s/k3s.yaml`。仓库代码由 ArgoCD 从 Gitea 拉取，不依赖本机文件同步。

## 前置条件（不满足会 fail，不会硬装）

1. shared 已装 k3s，`kubectl` / `helm` 可执行
2. `192.168.5.103` 的 Gitea（`:3000`）与 zot（`:20000`）可达
3. `gitops-infra` 已 push 到 Gitea 的 `main` 分支
4. Gitea 账号密码 / token —— 通过环境变量注入，**不写入仓库**

## 凭据

```bash
export GITEA_USER=<用户名>
export GITEA_PASSWORD=<密码或 token>
```

playbook 用 `lookup('env', ...)` 读取，Secret 只落在集群内（`infra-argocd` namespace），不进 git、不进本目录任何文件。

## 使用

```bash
cd pve-minipc/ansible/gitops-infra

./run.sh ping        # SSH 连通性
./run.sh preflight   # k3s / kubectl / helm / Gitea / zot / 仓库文件检查
./run.sh install     # 完整安装
./run.sh verify      # 复核状态
```

## 安装流程

`install.yml` 分 6 阶段：

1. **前置检查**：kubectl、cluster、helm、Gitea:3000、zot:20000、Gitea 上 `values.yaml` 是否存在
2. **凭据校验**：读环境变量，缺失即 fail
3. **namespace + Secret**：建 `infra-argocd`；创建 Gitea git repository Secret 和 zot OCI repository Secret（`insecureOCIForceHttp=true`，URL 精确到 argo-cd chart）
4. **初始 ArgoCD**：`helm upgrade --install` 直装 chart `10.11.1`，values 从 Gitea raw 拉取，`--atomic --wait`
5. **应用 bootstrap**：`platform-project.yaml` → `argocd/app.yaml`（转自管理）→ `root-app.yaml`（生成 4 个 ApplicationSet）
6. **验证**：输出 pods / applicationsets / applications

**鸡生蛋处理**：`bootstrap/argocd/app.yaml` 本身是 Argo Application CR，必须先有 controller 才能 apply。所以初始安装用 helm CLI 直装，controller 起来后再 apply 该文件转为 ArgoCD 自管理。

## 文件

| 文件 | 作用 |
|---|---|
| `inventory.ini` | shared 节点 192.168.5.10，root/root |
| `ansible.cfg` | host_key_checking=False，yaml 输出 |
| `install.yml` | 主流程（6 阶段） |
| `run.sh` | ping / preflight / install / verify |

## 幂等性

- `helm upgrade --install` 重复执行不报错
- Secret 和 bootstrap 文件用 `kubectl apply`，重复执行不产生副作用
- namespace 用 `create --dry-run | apply` 模式

## 注意

- `install.yml` 里的 chart 版本 `10.11.1` 与 `gitops-infra/README.md` 版本基线一致，升级时两处同步改
- ArgoCD 默认密码 `admin123` 已写死在 `bootstrap/argocd/values.yaml` 的 bcrypt hash 中（见该仓库 README）
- 修改密码时注意 `admin.passwordMtime` 必须是过去时间，否则 token 全部失效
- 本 playbook **不注册 dev/staging/prod 集群**，按 `gitops-infra/README.md` 那是后续步骤；root-app 会生成 4 个 ApplicationSet，但只有 shared 集群可用
