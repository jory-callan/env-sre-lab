#!/usr/bin/env bash
# =============================================================================
# baseline.sh - PVE 不可变基础设施模板基线
# 仅含业务无关的系统基线，不含任何 k3s / 容器运行时相关内容
# 在模板制作阶段执行一次，烤进镜像；克隆出来的节点开箱即用
# 幂等：重复执行安全，配置无变化不重启
#
# 用法:
#   bash baseline.sh            系统基线 (幂等, 可在任意节点重复执行)
#   bash baseline.sh cleanup    清理运行时身份 (建模板前使用, 禁止在活节点执行)
# =============================================================================
set -euo pipefail

APT_MIRROR="${APT_MIRROR:-mirrors.aliyun.com}"
TIMEZONE="${TIMEZONE:-Asia/Shanghai}"
TMPL_DIR="${TMPL_DIR:-/tmp/tmpl}"

log()  { echo -e "\033[0;36m[信息]\033[0m $*"; }
ok()   { echo -e "\033[0;32m[完成]\033[0m $*"; }
skip() { echo -e "\033[0;33m[跳过]\033[0m $*"; }
die()  { echo -e "\033[0;31m[失败]\033[0m $*" >&2; exit 1; }
hr()   { echo -e "\n\033[0;90m---------- $* ----------\033[0m"; }

# 写文件：stdin 为内容；与现有文件相同则跳过 (返回 1=无变化)
write_if_changed() {
  local path="$1" tmp
  tmp="$(mktemp)"
  cat > "${tmp}"
  if [[ -f "${path}" ]] && cmp -s "${tmp}" "${path}"; then
    rm -f "${tmp}"
    return 1
  fi
  mkdir -p "$(dirname "${path}")"
  mv "${tmp}" "${path}"
  chmod 644 "${path}"
}

[[ ${EUID} -eq 0 ]] || die "需要 root 权限"

# ------------------------------ 01 apt 镜像源 --------------------------------
setup_apt_source() {
  hr "01 配置 apt 镜像源"
  # Ubuntu 24.04 使用 deb822 格式 /etc/apt/sources.list.d/ubuntu.sources
  local sf=/etc/apt/sources.list.d/ubuntu.sources
  if [[ -f "${sf}" ]]; then
    if grep -q "${APT_MIRROR}" "${sf}" 2>/dev/null; then
      skip "apt 源已指向 ${APT_MIRROR}"
    else
      sed -i "s#https\?://archive\.ubuntu\.com#https://${APT_MIRROR}#g; s#https\?://security\.ubuntu\.com#https://${APT_MIRROR}#g" "${sf}"
      ok "apt 源 (deb822) 已切换为 ${APT_MIRROR}"
    fi
  elif [[ -f /etc/apt/sources.list ]]; then
    if grep -q "${APT_MIRROR}" /etc/apt/sources.list 2>/dev/null; then
      skip "apt 源已指向 ${APT_MIRROR}"
    else
      sed -ri "s#https?://(archive\\.ubuntu\\.com|security\\.ubuntu\\.com)#https://${APT_MIRROR}#g" /etc/apt/sources.list
      ok "apt 源已切换为 ${APT_MIRROR}"
    fi
  else
    die "未找到 apt 源配置文件"
  fi
}

# ------------------------------ 02 基础软件包 --------------------------------
setup_packages() {
  hr "02 安装基础软件包"
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  apt-get install -y -qq \
    curl wget vim nano jq tree htop lsof rsync bash-completion \
    net-tools iputils-ping dnsutils tcpdump \
    chrony conntrack socat ipvsadm ipset \
    nfs-common open-iscsi \
    qemu-guest-agent \
    linux-modules-extra-$(uname -r) \
    ncdu iotop sysstat mtr-tiny \
    ca-certificates gnupg lsb-release software-properties-common \
    >/dev/null
  ok "基础软件包已就绪"
}

# ------------------------------ 03 SSH ---------------------------------------
setup_ssh() {
  hr "03 配置 SSH 密码登录"
  # 账号密码不在此设置: 模板首启由 first.sh 的 snippet 注入 root/root,
  # 克隆 VM 由 Terraform 的 user_account 注入 var.vm_root_password。
  # 本函数只负责打开 sshd 的密码登录通道, 否则上面注入的密码无法远程登录。

  # sshd: 允许 root 密码登录 + 密码认证
  # 注意: sshd 同名参数先生效, Include 按文件名升序加载
  # cloud image 的 60-cloudimg-settings.conf 会写 PasswordAuthentication no,
  # 必须删除; 管理文件用 00- 前缀保证排在最前
  rm -f /etc/ssh/sshd_config.d/*.conf
  if cat <<'EOF' | write_if_changed /etc/ssh/sshd_config.d/00-template.conf
# 由 baseline.sh 管理
PermitRootLogin yes
PasswordAuthentication yes
PubkeyAuthentication yes
EOF
  then
    ok "sshd 已开启 root 密码登录"
  else
    skip "sshd 配置无变化"
  fi
  # 删除 60- 文件后必须 reload 才能让内存中的 sshd 配置生效
  systemctl reload ssh 2>/dev/null || systemctl restart ssh 2>/dev/null || systemctl restart sshd 2>/dev/null || true
}

# ------------------------------ 04 关闭 swap ---------------------------------
disable_swap() {
  hr "04 关闭 swap"
  if [[ -n "$(swapon --show=NAME --noheadings 2>/dev/null || true)" ]]; then
    swapoff -a
    sed -ri '/\sswap\s/s/^/#/' /etc/fstab
    ok "已关闭 swap 并注释 fstab"
  else
    skip "swap 已是关闭状态"
  fi
}

# ------------------------------ 05 关闭防火墙 --------------------------------
disable_firewall() {
  hr "05 关闭防火墙"
  if ! command -v ufw >/dev/null 2>&1; then
    skip "未安装 ufw"
  elif ! ufw status 2>/dev/null | grep -q "Status: active"; then
    skip "ufw 已是 inactive"
  else
    ufw --force disable
    ok "ufw 已关闭"
  fi
}

# ------------------------------ 06 时区与时间同步 ----------------------------
setup_time() {
  hr "06 配置时区与 chrony"
  if [[ "$(timedatectl show -p Timezone --value 2>/dev/null || true)" == "${TIMEZONE}" ]]; then
    skip "时区已是 ${TIMEZONE}"
  else
    timedatectl set-timezone "${TIMEZONE}"
    ok "时区已设置为 ${TIMEZONE}"
  fi
  systemctl enable --now chrony >/dev/null 2>&1 || true
  if cat <<'EOF' | write_if_changed /etc/chrony/chrony.conf
# 由 baseline.sh 管理
driftfile /var/lib/chrony/chrony.drift
makestep 1.0 3
rtcsync
sourcedir /run/chrony-dhcp
server ntp.aliyun.com iburst
server ntp.tencent.com iburst
server time.cloudflare.com iburst
EOF
  then
    systemctl restart chrony
    ok "chrony 配置已更新并重启"
  else
    skip "chrony 配置无变化"
  fi
}

# ------------------------------ 07 内核模块与参数 ----------------------------
setup_kernel() {
  hr "07 内核模块与参数优化"
  if printf "overlay\nbr_netfilter\nnf_conntrack\nnfs\nnfsd\nnfs_acl\n" \
    | write_if_changed /etc/modules-load.d/template.conf; then
    ok "已写入 /etc/modules-load.d/template.conf"
  else
    skip "内核模块配置无变化"
  fi
  for m in overlay br_netfilter nf_conntrack; do modprobe "${m}" 2>/dev/null || true; done
  # nfsd 相关模块按需加载（依赖 linux-modules-extra）
  for m in sunrpc lockd nfs nfs_acl nfsd; do modprobe "${m}" 2>/dev/null || true; done

  if cat <<'EOF' | write_if_changed /etc/sysctl.d/99-template.conf
# 由 baseline.sh 管理
net.bridge.bridge-nf-call-iptables = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward = 1
net.ipv4.conf.all.forwarding = 1
net.ipv6.conf.all.forwarding = 1
net.netfilter.nf_conntrack_max = 1048576
net.core.somaxconn = 65535
net.ipv4.tcp_max_syn_backlog = 8192
net.core.netdev_max_backlog = 16384

kernel.panic = 10
kernel.panic_on_oops = 1
vm.overcommit_memory = 1
vm.swappiness = 0
fs.inotify.max_user_instances = 8192
fs.inotify.max_user_watches = 1048576
fs.file-max = 2097152
fs.nr_open = 2097152
EOF
  then
    ok "已写入 /etc/sysctl.d/99-template.conf"
  else
    skip "sysctl 配置无变化"
  fi
  sysctl --system >/dev/null 2>&1
  ok "内核模块与参数已应用"
}

# ------------------------------ 08 limits -------------------------------------
setup_limits() {
  hr "08 limits 配置"
  if cat <<'EOF' | write_if_changed /etc/security/limits.d/99-template.conf
# 由 baseline.sh 管理
* soft nofile 1048576
* hard nofile 1048576
* soft nproc 65536
* hard nproc 65536
root soft nofile 1048576
root hard nofile 1048576
EOF
  then ok "limits 已配置"; else skip "limits 无变化"; fi
}

# ------------------------------ 09 journald 限额 ------------------------------
setup_journald() {
  hr "09 journald 限额"
  if cat <<'EOF' | write_if_changed /etc/systemd/journald.conf.d/99-template.conf
# 由 baseline.sh 管理
[Journal]
SystemMaxUse=2G
SystemKeepFree=4G
SystemMaxFileSize=200M
MaxRetentionSec=4week
ForwardToSyslog=no
EOF
  then
    systemctl restart systemd-journald
    ok "journald 限额已配置"
  else
    skip "journald 无变化"
  fi
}

# ------------------------------ 10 bash 环境优化 -----------------------------
setup_bashrc() {
  hr "10 bash 环境优化"
  if cat <<'EOF' | write_if_changed /etc/profile.d/template.sh
# 由 baseline.sh 管理
export HISTTIMEFORMAT="%F %T "
export HISTSIZE=10000
export HISTFILESIZE=20000
export EDITOR=vim
alias ll='ls -lh --color=auto'
alias la='ls -lah --color=auto'
alias grep='grep --color=auto'
# 命令历史实时追加，多会话不丢
shopt -s histappend 2>/dev/null || true
PROMPT_COMMAND='history -a'
EOF
  then ok "profile.d 已配置"; else skip "profile.d 无变化"; fi
  chmod 644 /etc/profile.d/template.sh
}

# ------------------------------ 11 QGA 服务 ----------------------------------
setup_qga() {
  hr "11 确保 qemu-guest-agent 运行"
  systemctl enable --now qemu-guest-agent >/dev/null 2>&1 || true
  if systemctl is-active --quiet qemu-guest-agent; then
    ok "qemu-guest-agent active"
  else
    skip "qemu-guest-agent 未运行（可能未在 VM 内，模板制作阶段可忽略）"
  fi
}

# ------------------------------ 12 禁用 apt 自动更新 -------------------------
disable_auto_apt() {
  hr "12 禁用 apt 自动更新"
  export DEBIAN_FRONTEND=noninteractive
  export NEEDRESTART_MODE=l

  # 1) 先卸载自动更新组件：这些包的 conffile 会覆盖同名定时配置，
  #    所以必须在 purge 之后再用自己的文件名写配置。
  local pkgs=() p
  for p in unattended-upgrades update-notifier-common; do
    if dpkg-query -W -f='${Status}' "${p}" 2>/dev/null | grep -q '^install ok installed$'; then
      pkgs+=("${p}")
    fi
  done
  if (( ${#pkgs[@]} )); then
    apt-get purge -y -qq "${pkgs[@]}" >/dev/null
    ok "已卸载 ${pkgs[*]}"
  else
    skip "自动更新组件未安装"
  fi

  # 2) purge 之后写自己的配置：APT::Periodic 全部归零
  if cat <<'EOF' | write_if_changed /etc/apt/apt.conf.d/99-no-auto-upgrades.conf
# 由 baseline.sh 管理: 禁止 apt 自动更新
APT::Periodic::Update-Package-Lists "0";
APT::Periodic::Download-Upgradeable-Packages "0";
APT::Periodic::AutocleanInterval "0";
APT::Periodic::Unattended-Upgrade "0";
EOF
  then ok "APT::Periodic 已全部归零"; else skip "APT::Periodic 配置无变化"; fi

  # 3) 停掉并 mask apt 定时单元：disable 不够，mask 才拦得住被依赖拉起
  systemctl stop apt-daily.timer apt-daily-upgrade.timer \
    apt-daily.service apt-daily-upgrade.service 2>/dev/null || true
  systemctl mask apt-daily.timer apt-daily-upgrade.timer \
    apt-daily.service apt-daily-upgrade.service \
    unattended-upgrades.service 2>/dev/null || true
  ok "apt 定时单元已 mask"

  # 4) needrestart 只报告不重启；用 conf.d drop-in，不动主配置
  if [[ -d /etc/needrestart/conf.d ]]; then
    if cat <<'EOF' | write_if_changed /etc/needrestart/conf.d/99-template.conf
# 由 baseline.sh 管理
$nrconf{restart} = 'l';
EOF
    then ok "needrestart 已设为仅列出"; else skip "needrestart 配置无变化"; fi
    # 24.04 的 apt hook 可能带 -m u，优先级高于 needrestart.conf
    if [[ -f /etc/apt/apt.conf.d/99needrestart ]]; then
      sed -i 's/needrestart -m u/needrestart/g' /etc/apt/apt.conf.d/99needrestart
      ok "已移除 needrestart apt hook 的 -m u"
    fi
  fi

  # 5) cloud-init 不执行 apt 动作；不禁用 cloud-init 本身，保留 SSH key/用户/网络注入
  #    注: user-data 若显式写 package_upgrade: true 仍会生效，模板流程不注入该配置。
  if cat <<'EOF' | write_if_changed /etc/cloud/cloud.cfg.d/99-no-apt.cfg
# 由 baseline.sh 管理: cloud-init 不执行 apt 更新
apt_update: false
apt_upgrade: false
apt_reboot_if_required: false
package_update: false
package_upgrade: false
package_reboot_if_required: false
EOF
  then ok "cloud-init apt 动作已关闭"; else skip "cloud-init apt 配置无变化"; fi
}

# ------------------------------ 13 清理 apt 缓存 -----------------------------
cleanup_apt() {
  hr "12 清理 apt 缓存"
  apt-get clean -qq
  rm -rf /var/lib/apt/lists/*
  ok "apt 缓存已清理"
}

# ------------------------------ 14 cloud-init 固化 ---------------------------
setup_cloud_init() {
  hr "13 固化 cloud-init 配置"
  if [[ -f "${TMPL_DIR}/99-template-cloud-init.cfg" ]]; then
    install -m 0644 "${TMPL_DIR}/99-template-cloud-init.cfg" \
      /etc/cloud/cloud.cfg.d/99-template-cloud-init.cfg
    ok "已安装 99-template-cloud-init.cfg"
  else
    skip "未提供 99-template-cloud-init.cfg (手工执行场景, 跳过)"
  fi
}

# ------------------------------ 15 版本记录 ----------------------------------
setup_version() {
  hr "14 记录模板版本"
  local note="" meta_id="" meta_name=""
  [[ -f "${TMPL_DIR}/note.txt" ]] && note="$(cat "${TMPL_DIR}/note.txt")"
  if [[ -f "${TMPL_DIR}/meta.txt" ]]; then
    meta_id="$(sed -n 's/^id=//p' "${TMPL_DIR}/meta.txt")"
    meta_name="$(sed -n 's/^name=//p' "${TMPL_DIR}/meta.txt")"
  fi
  if [[ -z "${note}${meta_id}${meta_name}" ]]; then
    skip "无版本信息 (手工执行场景, 跳过)"
    return 0
  fi
  {
    echo "------------------------------------------------------------"
    echo "  time: $(date '+%Y-%m-%d %H:%M:%S %z')"
    [[ -n "${meta_id}" ]]   && echo "  id: ${meta_id}"
    [[ -n "${meta_name}" ]] && echo "  name: ${meta_name}"
    [[ -n "${note}" ]]      && echo "  note: ${note}"
    echo "------------------------------------------------------------"
  } >> /root/version.txt
  ok "已追加 /root/version.txt"
}

# ------------------------------ cleanup --------------------------------------
run_cleanup() {
  hr "清理运行时身份"
  cloud-init clean --logs --seed
  truncate -s 0 /etc/machine-id
  rm -f /var/lib/dbus/machine-id /etc/ssh/ssh_host_* /etc/netplan/50-cloud-init.yaml
  rm -f /root/.bash_history
  journalctl --vacuum-time=1s >/dev/null 2>&1 || true
  find /var/log -type f \( -name '*.gz' -o -name '*.1' \) -delete 2>/dev/null || true
  : > /var/log/wtmp; : > /var/log/btmp; : > /var/log/auth.log
  apt-get clean -qq || true
  rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*
  sync
  ok "身份与缓存已清理"
}

# ================================== 主流程 ===================================
run_baseline() {
  setup_apt_source
  setup_packages
  setup_ssh
  disable_swap
  disable_firewall
  setup_time
  setup_kernel
  setup_limits
  setup_journald
  setup_bashrc
  setup_qga
  disable_auto_apt
  setup_cloud_init
  setup_version
  cleanup_apt
  echo
  ok "========== 模板基线完成 =========="
}

case "${1:-baseline}" in
  baseline) run_baseline ;;
  cleanup)  run_cleanup ;;
  *)        die "用法: $0 [baseline|cleanup]" ;;
esac
