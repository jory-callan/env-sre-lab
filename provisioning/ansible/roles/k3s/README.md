# K3s Ansible Role

通过 Ansible 自动化安装 k3s 集群，支持 Server + Agent 混合部署。

## 设计原则

- **配置文件是纯 YAML，不是模板** — 动态值通过 `replace`/`lineinfile`/`blockinfile` 注入占位符
- **占位符统一** — 所有待替换值用 `__CHANGEME_*__` 格式，一眼可识别
- **已安装检测** — 通过 `which k3s` 判断，已安装则跳过安装步骤（配置始终重新部署）

## 变量

| 变量 | 说明 | 默认值 |
|------|------|--------|
| `k3s_version` | k3s 版本 | 必填 |
| `k3s_token` | 集群认证 token | 必填 |
| `k3s_data_dir` | 数据目录 | 必填 |
| `k3s_tls_san` | 额外 TLS SAN 条目（JSON 数组） | 可选 |
| `k3s_enable_flannel` | 是否启用 k3s 内置 CNI（flannel），见下文 | `false` |

## 主机组

```ini
[k3s_server]
k3s-server-1 ansible_host=192.168.5.123

[k3s_agent]
k3s-agent-1 ansible_host=192.168.5.124
k3s-agent-2 ansible_host=192.168.5.125

[k3s_cluster:children]
k3s_server
k3s_agent
```

**`ansible_host` 为必填项。** 节点的地址注入（tls-san、`/etc/hosts` 托管块、加入地址）
一律读取 `ansible_host` / `inventory_hostname` 这两个 inventory 变量，不使用
`ansible_default_ipv4` / `ansible_hostname` 这类 gathered facts。

原因：`playbooks/k3s.yml` 对 `k3s_server` 使用 `serial: 1`，Ansible 按批次收集 facts，
首批次看不到其他节点的 facts——用 fact 会导致多节点首次安装时 tls-san 被静默写残
（被 `selectattr` 过滤掉）或直接 fatal。inventory 变量则对全部主机全程可见。

因此**变更节点 IP 只需修改 `hosts.ini`**，无需改动任何角色代码。

主机名使用 `inventory_hostname`（即上游清单里的名字），与
`roles/linux-init/tasks/hostname.yml` 设置的系统 hostname、以及 k3s 默认的 node name
三者一致。

## 执行顺序

1. `k3s_server` 组串行执行（`serial: 1`）— 首节点 `cluster-init: true`，其余通过首节点主机名加入
2. `k3s_agent` 组并行执行 — 全部通过首节点主机名连接 API Server

## CNI 网络插件

由 `k3s_enable_flannel` 控制，对应 `config.yaml` 的 `flannel-backend`：

| 取值 | `flannel-backend` | 效果 |
|------|-------------------|------|
| `false`（默认） | `none` | 不启用内置 CNI，网络交给**外部 CNI**（如 Cilium） |
| `true` | `vxlan` | 启用 k3s 内置 flannel，开箱即用 |

### 默认 `false` 时节点是 NotReady（预期行为）

CNI 是节点 Ready 的硬前提——kubelet 的 Ready 判定包含 "network plugin ready" 一项。
所以 `flannel-backend: none` 且外部 CNI 尚未安装时：

- 节点状态为 `NotReady`，被自动打上 `node.kubernetes.io/not-ready:NoSchedule` 污点
- `kubectl describe node` 显示 `NetworkPluginNotReady ... cni plugin not initialized`
- coredns / local-path-provisioner / metrics-server 全部 `Pending`
- 任何普通 Pod 报 `0/1 nodes are available: 1 node(s) had untolerated taint
  {node.kubernetes.io/not-ready: }`

**这不是故障，也不是单节点导致的**——单节点集群调度 Pod 完全正常。
装上外部 CNI 后节点会自动 Ready，污点自动移除，上述 Pod 全部自愈。

`install.yml` 的「等待节点 Ready」只在 `k3s_enable_flannel=true` 时执行；
默认路径跳过，避免在外部 CNI 装上之前硬等到超时失败。

### 切换须知

切换该开关会让 k3s 重启并更换 CNI。**建议在部署外部 CNI 之前决定好**——
集群已经在跑之后再切，可能残留上一套 CNI 的 iptables / eBPF 规则。

## 配置文件

| 文件 | 目标路径 | 说明 |
|------|----------|------|
| `files/config.yaml` | `/etc/rancher/k3s/config.yaml` | Server 配置（含 apiserver/etcd/kubelet 参数） |
| `files/config-agent.yaml` | `/etc/rancher/k3s/config.yaml` | Agent 配置（精简版） |
| `files/registries.yaml` | `/etc/rancher/k3s/registries.yaml` | 镜像源配置（私有 registry 代理） |

## 动态注入

| 占位符 | 注入值 | 适用节点 |
|--------|--------|----------|
| `__CHANGEME_TOKEN__` | `k3s_token` | 所有节点 |
| `__CHANGEME_DATA_DIR__` | `k3s_data_dir` | 所有节点 |
| `__CHANGEME_FLANNEL_BACKEND__` | `none` / `vxlan`（由 `k3s_enable_flannel` 决定） | Server |
| `__CHANGEME_CLUSTER_INIT__` | `cluster-init: true/false` | Server |
| `__CHANGEME_SERVER_URL__` | `server: https://首节点主机名:6443` | 加入的 Server |
| `__CHANGEME_SERVER_HOST__` | 首节点主机名 | Agent |
| `__CHANGEME_TLS_SAN_IPS__` | 所有 server 节点 IP | Server |
| `__CHANGEME_TLS_SAN_HOSTNAMES__` | 所有 server 节点 hostname | Server |
| `__CHANGEME_TLS_SAN_EXTRA__` | `k3s_tls_san` 数组条目 | Server |

## 自动维护

### /etc/hosts

通过 `blockinfile` 维护以下映射（标记块 `# === K3S MANAGED BLOCK ===`）：

- 所有 server 节点 hostname → `ansible_host` 对应的 IP
- `k3s_tls_san` 中的**域名**条目 → 「首个 server 节点」的地址
  （IP 条目会被正则过滤掉，不重复写入）

server 与 agent 都会写入该托管块——加入节点必须在启动 k3s 之前就能解析首节点主机名，
而该任务位于 `config.yml`，执行顺序早于 `install.yml`。

用户自定义的 `/etc/hosts` 条目不受影响。

无 keepalived/VIP 方案：域名统一解析到首个 server 节点。多节点时若首节点宕机，
这些域名会随之失效——这正是当初引入 VIP 要解决的问题，当前按「无 HA」取舍。

### 加入地址使用主机名

`config.yaml` / `config-agent.yaml` 的 `server:` 注入首节点**主机名**而非 IP，
配合上面的 `/etc/hosts` 托管块实现：节点 IP 变化时只改 `hosts.ini` 重跑即可。

### 关于 etcd 与动态 IP（重要限制）

tls-san 保证的是「新增节点加入时连接地址落在证书 SAN 内」，不会 TLS 校验失败。
但 **etcd 成员的 peer URL 是按 IP 绑定的**（`https://<ip>:2380`，只有 member 名字用节点名）：

- **server 节点换 IP → etcd 成员失联**，需人工 `member remove` / `member add` 甚至重建集群。
  hostname、tls-san 都无法规避，这是 etcd 的架构约束。
- **agent 节点不参与 etcd**，可以自由使用动态 IP。

结论：**server 节点请使用静态 IP 或 DHCP 保留地址固定住**；agent 节点可以动态。

## 使用

```bash
cd ansible

# 安装
bash run.sh k3s

# 卸载（手动运行，不自动执行）
bash run.sh k3s --tags uninstall -l <host>
```
