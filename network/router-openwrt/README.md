# openwrt 相关命令

```bash
# ---------- 无需重启，立即生效 ----------
# 网络接口（LAN/WAN 的 IP、网关、DNS 等）
uci commit network && /etc/init.d/network reload
# 无线（Wi-Fi 的 SSID、密码、信道、功率等）
uci commit wireless && wifi reload
# 防火墙（端口转发、过滤规则等）
uci commit firewall && /etc/init.d/firewall reload
# ‌DHCP / DNS（dnsmasq 相关设置）‌
uci commit dhcp && /etc/init.d/dnsmasq restart
# 系统级配置（主机名、时区、日志等）‌
uci commit system && /etc/init.d/system reload（或重启对应服务如 log）
# 定时任务（Cron）‌
uci commit system && /etc/init.d/cron restart
```