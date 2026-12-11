# PVE CPU 性能模式

一台 ES 工程 U 的迷你主机（8C16T），默认 `performance + performance` 双激进策略，空闲也跑 3–4GHz，温度 60°C+ 导致风扇狂转。此脚本一键切换三种模式，并写入开机自启。

## 用法

执行

```bash
# 远程执行
ssh root@192.168.5.2 'bash -s' performance < ./cpu-profile.sh

# 在 PVE 上以 root 执行：
chmod +x cpu-profile.sh
./cpu-profile.sh balance      # 均衡（日常推荐）
./cpu-profile.sh performance  # 性能
./cpu-profile.sh powersave    # 节电
./cpu-profile.sh clean        # 清理历史残留（旧 service + 脚本副本）
```

| 模式 | governor | EPP | 说明 |
|---|---|---|---|
| `performance` | performance | performance | 全核长期高频，性能最强，最热最吵 |
| `balance` | powersave | balance_performance | 空闲降到 ~900MHz，负载来了自动升频。实测温度 68°C → 50°C，VM 延迟正常 |
| `powersave` | powersave | power | 更保守，最省电最凉，高负载时性能释放更慢 |

## 原理

intel_pstate 驱动下只有 `performance` / `powersave` 两个 governor，配合 EPP（energy_performance_preference）调节策略：
- `powersave` 在 intel_pstate 里**不是**锁最低频，而是按需动态调频，空闲才降下来。
- EPP 决定升频积极度：`performance` 最激进，`balance_performance` 折中，`power` 最保守。

脚本同时生成 `/etc/systemd/system/pve-cpu-profile.service`（oneshot），保证重启后模式不丢。

## 回滚

恢复原厂默认（性能模式）：

```bash
./cpu-profile.sh performance
```

彻底移除自启：

```bash
systemctl disable --now pve-cpu-profile.service
```
