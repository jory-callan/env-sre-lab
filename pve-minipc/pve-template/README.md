# PVE Ubuntu 24.04 模板构建

基于官方 cloud image 制作 k3s 节点底座模板，无 GUI。所有脚本在 PVE 宿主机执行，VM 内动作走 `qm guest exec`，不需要 SSH。

## 文件

| 文件 | 作用 |
|---|---|
| `first.sh` | 官方 qcow2 → 首个模板 |
| `update.sh` | 现有模板 → 新版本（full clone） |
| `lib.sh` | 两者共用：等 QGA / 投递文件 / guest exec / 转模板 |
| `files/baseline.sh` | 唯一系统改动入口：baseline + cleanup |
| `files/99-template-cloud-init.cfg` | cloud-init 固化 |

## 前置条件

1. PVE 宿主机 root 可执行 `qm`。
2. cloud image 放到 `/var/lib/vz/template/iso/ubuntu-24.04.5-live-server-cloudimg-amd64.img`，路径不同用 `IMAGE=` 覆盖。
3. `local` 存储启用 `snippets`：在 `pve-minipc/ansible/pve` 执行 `./run.sh storage`（幂等，落盘在 `storage.yml`）。`local-lvm` 空间充足；目标 VMID 未占用。

## 使用

```bash
# 同步到 PVE
rsync -a --delete pve-minipc/template/ root@192.168.5.2:/root/template-mk/

# 首个模板（901）
ssh root@192.168.5.2 '/root/template-mk/first.sh -i 901 -n tpl-ubuntu-2404 -m "第一版"'

# 派生新版本
ssh root@192.168.5.2 '/root/template-mk/update.sh -i 902 -f 901 -n tpl-ubuntu-2404-v2 -m "更新基线"'
```

参数：`-i` 新 VMID（未占用）、`-n` 模板名、`-m` 备注（写入 `/root/version.txt`）；`update.sh` 另有 `-f` 必填，基础模板 ID。更新**必须 full clone**。

## 流程

- `first.sh`：create + importdisk + resize 60G + virtio-scsi-single(iothread,discard) → 首启 cloud-init 装 QGA → 等 QGA → 删 `cicustom` → baseline → cleanup → 关机 → `qm template`
- `update.sh`：`qm clone --full 1` → 启动等 QGA → baseline → cleanup → 关机 → `qm template`

`baseline.sh`：

```bash
bash baseline.sh          # 系统基线，幂等
bash baseline.sh cleanup  # 清运行时身份，仅建模板前；禁止在业务节点执行
```

## 验证

```bash
qm config 901 | grep -E '^(name|template|ciupgrade|scsihw|scsi0):'
```

期望：`template: 1`、`ciupgrade: 0`、`scsihw: virtio-scsi-single`、scsi0 60G。

建议克隆验证后销毁：

```bash
qm clone 901 950 --name ci-check --full 1 && qm start 950
# QGA 就绪后
qm guest exec 950 -- /bin/bash -c 'hostname; systemctl is-active qemu-guest-agent; sshd -T | grep -i "^passwordauthentication"; grep "^URIs" /etc/apt/sources.list.d/ubuntu.sources; cat /root/version.txt'
qm stop 950 && qm destroy 950 --purge
```

预期：hostname 为 VM 名、QGA active、`passwordauthentication yes`、apt 源为 aliyun、version.txt 有记录。

## 关键说明

- 固化项写在 `/etc/cloud/cloud.cfg.d/99-template-cloud-init.cfg`：`package_upgrade: false` + `apt_preserve_sources_list: true` + `ssh_pwauth: true`，配合 PVE `ciupgrade=0`，防止克隆首启升级或重写 apt 源。
- SSH 密码登录由 `/etc/ssh/sshd_config.d/00-template.conf` 管理；sshd 同名参数先生效、Include 按文件名升序，故用 `00-` 前缀，并删除 cloud image 自带的 `60-cloudimg-settings.conf`（其 `PasswordAuthentication no` 会覆盖）。
- `first.sh` 首启 snippet 用后即删（含 `cicustom` 与 snippet 文件），模板不携带，克隆不会重复装包。
- 模板不含 k3s / 容器运行时，节点组件由 Ansible 启动后注入。
- Terraform `k3s_template_id` / `lb.template_id` 指向克隆基座；换模板 ID 会 ForceNew，已有集群必须滚动替换。
- 失败即停、VM 保留：用 `qm status/config <id>` 排查，`qm unlock <id>` 解克隆锁，放弃则 `qm stop <id> && qm destroy <id> --purge`。
