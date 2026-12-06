# Valkey — 测试实例

KubeBlocks 管理的 Valkey replication-8 集群，含 Sentinel 高可用。

## 版本

| 组件 | 版本 |
|------|------|
| Valkey | 8.1.8 |
| 拓扑 | replication-8 |
| Sentinel | 3 副本 |

## 部署

```bash
# 基础部署（含 PDB/监控/告警/Grafana）
bash install.sh install

# 追加网络隔离
bash install.sh install --network

# 启用备份调度（单独操作）
bash install.sh backup enable
```

## 访问

```bash
# 主节点
kubectl -n valkey get svc valkey-valkey-valkey

# 哨兵
kubectl -n valkey get svc valkey-valkey-sentinel-valkey-sentinel
```

## 验证

```bash
kubectl -n valkey get pods -l app.kubernetes.io/instance=valkey
kubectl -n valkey get cluster valkey
```

## 资产清单

| 资产 | 默认部署 | 位置 |
|------|---------|------|
| PodDisruptionBudget | ✅ | `common/pdb.yaml` |
| VMPodScrape（监控采集） | ✅ | `common/vmpodscrape.yaml` |
| VMRule（告警规则 6 条） | ✅ | `common/vmrule-alerts.yaml` |
| Grafana Dashboard | ✅ | `common/grafana-dashboard.yaml` |
| CiliumNetworkPolicy | `--network` 启用 | `common/network-policy.yaml` |
| BackupSchedule | `backup enable` 启用 | `backup-enable.yaml` |
| Restore 参考 | 按需 | `restore.yaml` |
