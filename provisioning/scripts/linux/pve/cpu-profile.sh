#!/usr/bin/env bash
# PVE CPU 性能模式切换 (intel_pstate)
# 用法: ./cpu-profile.sh performance|balance|powersave|clean
set -e

SVC=/etc/systemd/system/pve-cpu-profile.service

apply_now() {
  local gov="$1" epp="$2"
  for g in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
    [ -w "$g" ] && echo "$gov" > "$g"
  done
  for e in /sys/devices/system/cpu/cpu*/cpufreq/energy_performance_preference; do
    [ -w "$e" ] && echo "$epp" > "$e"
  done
}

case "${1:-}" in
  performance) GOV=performance; EPP=performance ;;
  balance)     GOV=powersave;   EPP=balance_performance ;;
  powersave)   GOV=powersave;   EPP=power ;;
  clean)
    systemctl disable --now pve-cpu-profile.service 2>/dev/null || true
    rm -f "$SVC"; systemctl daemon-reload
    echo "已移除开机自启 service"; exit 0 ;;
  *) echo "用法: $0 {performance|balance|powersave|clean}"; exit 1 ;;
esac

# 即时生效
apply_now "$GOV" "$EPP"

# 写入开机自启 service（用当前模式覆盖）
cat > "$SVC" <<EOF
[Unit]
Description=CPU profile: ${1}
After=systemd-modules-load.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/bin/env bash -c 'for g in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do [ -w \$g ] && echo ${GOV} > \$g; done; for e in /sys/devices/system/cpu/cpu*/cpufreq/energy_performance_preference; do [ -w \$e ] && echo ${EPP} > \$e; done'

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable pve-cpu-profile.service >/dev/null 2>&1

echo "已切换: ${1} (governor=${GOV}, epp=${EPP})，开机自动生效"