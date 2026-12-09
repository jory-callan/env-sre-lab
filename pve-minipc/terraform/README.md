# PVE 虚拟机编排（Terraform）

管理 1 台 LB（VM 100）+ 1 台服务型 VM（VM 150）+ 3 台 k3s 底座节点（VM 110/120/130）。全部从模板 901 full clone，显式声明所有 VM 级参数，不依赖模板继承值。k3s 节点只创建 VM + 静态 IP，不装 k3s（后续任务）。

## 插件

| 项 | 值 |
|---|---|
| Provider | `bpg/proxmox` |
| 版本 | `0.124.0`（`providers.tf` 精确锁定，`.terraform.lock.hcl` 锁 hash） |
| 来源 | 本地文件系统镜像 `~/.terraform.d/plugins`（`.terraformrc` 配置），不走公网 registry |
| 为什么用它 | 社区维护、支持完整 VM 生命周期：full clone、cloud-init、QGA、EFI/OVMF、startup 顺序；比官方 telmate 更新更活跃 |

初始化时从本地镜像取插件，首次执行 `terraform init` 即可，无需联网下载 provider。

## 前置条件

1. PVE `192.168.5.2`，节点名 `pve`，存在模板 VM 901（q35 + OVMF + host CPU，见 `../template/README.md` 与 `../ansible/pve/template-tune.yml`）。
2. API token：在 `../ansible/pve` 执行 `./run.sh tfauth` 生成（幂等）。**token 明文只在生成时打印一次**，立刻写入 `terraform.tfvars` 的 `pve_api_token`。
3. `terraform.tfvars` 已在 `.gitignore` 中，不会入库；换机器需重建。

## 初始化

```bash
cd pve-minipc/terraform

# 1. 首次初始化（读取本地插件镜像 + 生成 lock 文件）
terraform init

# 2. 检查配置
terraform fmt -check && terraform validate

# 3. 预览变更（确认是 1 to add / change，不是意外 destroy）
terraform plan

# 4. 应用
terraform apply
```

## 参数

`terraform.tfvars` 至少需要：

```hcl
pve_api_token = "terraform-prov@pve!terraform-token=<secret>"
```

其余都有默认值（`variables.tf`）：

| 变量 | 默认值 | 说明 |
|---|---|---|
| `pve_endpoint` | `https://192.168.5.2:8006/` | API 地址 |
| `pve_node` | `pve` | 节点名 |
| `vm_root_password` | `root` | cloud-init 注入的 root 密码 |
| `gateway` | `192.168.5.1` | 网关 |
| `lb` | `{ip="192.168.5.251", vmid=100, template_id=901, cores=1, memory=1024}` | LB 规格 |
| `svc` | `{ip="192.168.5.9", vmid=150, template_id=901, cores=2, memory=4096, disk_size=100, boot_order=13}` | 服务型 VM `vm-svc`，系统盘从模板 60G 扩到 100G |
| `k3s_nodes` | shared `110/4c/16G/.10`、staging `120/2c/8G/.30`、prod `130/2c/8G/.40` | 3 台 k3s 底座（key 即 `vm-<key>` 主机名，boot_order 10/11/12） |

修改 IP / VMID / 规格改 `lb` 对象，改完必须 `terraform plan` 确认影响范围。

## 文件

| 文件 | 作用 |
|---|---|
| `providers.tf` | provider 版本与连接（token 从变量注入） |
| `variables.tf` | 变量定义与默认值，含 `k3s_nodes` 三台规格表 |
| `locals.tf` | `locals.vm_nodes`：把 `lb` / `svc` / `k3s_nodes` 归一成节点表（key 即实例名），新增节点只改这里 |
| `nodes.tf` | 单一 `nodes` 资源（for_each）：clone 901、CPU/机型/BIOS/EFI/可选磁盘扩容/startup/cloud-init/网卡 |
| `outputs.tf` | 输出 `lb` 和 `k3s_nodes`（vmid/name/ip/cores/memory） |
| `terraform.tfvars` | 本地敏感值（不入库） |
| `.terraformrc` | 本地插件镜像路径 |
| `vm-resource-reference.tf.example` | 全量参数字典（40 顶层 + 22 块），带中文注释与字面值示例，不被加载 |

## 关键约定

- **显式声明优先**：clone 只复制磁盘内容；`cpu.type` / `machine` / `bios` / `efi_disk` / `scsi_hardware` 全部在 `nodes.tf` 写明。provider 默认是 `qemu64` / `pc` / `seabios`，不写就会被覆盖到默认值。
- **不要声明 `disk` 块**：clone 场景下 `disk.interface` 必填、`size` 默认 8，可能重建/缩容系统盘。磁盘参数（60G、discard=on、iothread=1）由模板 901 固化。
  唯一例外是 `vm-svc`：为把系统盘扩到 100G，显式声明 `disk` 且 `interface=scsi0`、`size=100`（只增不减），其余参数与模板保持一致。
- **启动顺序**：`startup { order=1, up_delay=300, down_delay=300 }`；`on_boot=true`，宿主机重启后自启。
- **apply 不要中途 kill**：full clone 60G 需要时间，中断会留下残缺 VM（配置建好、资源没应用），之后会撞 "already exists"。
- **guest 侧配置不归 terraform 管**：251 由 cloud-init 开机前静态注入；252-254 VIP + haproxy + 系统优化由 `../ansible/lb` 负责。terraform 重建 VM 后需重跑 `../ansible/lb/run.sh install`。
