# ApeCloud MySQL — 测试实例

KubeBlocks 管理的 ApeCloud MySQL 集群，Raft 协议高可用。

## 版本

| 组件 | 版本 |
|------|------|
| ApeCloud MySQL | 8.0.30 |
| 拓扑 | apecloud-mysql（Raft） |
| 副本数 | 3 |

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
kubectl -n mysql get svc apecloud-mysql-mysql
```

## 验证

```bash
kubectl -n mysql get pods -l app.kubernetes.io/instance=apecloud-mysql
kubectl -n mysql get cluster apecloud-mysql
```

## 存储

- **MySQL data:** 10Gi PVC，`nfs-client` StorageClass
- StorageClass 显式指定为 `nfs-client`，不使用默认值。

## 资产清单

| 资产 | 默认部署 | 位置 |
|------|---------|------|
| PodDisruptionBudget | ✅ | `common/pdb.yaml` |
| VMPodScrape（监控采集） | ✅ | `common/vmpodscrape.yaml` |
| VMRule（告警规则 7 条） | ✅ | `common/vmrule-alerts.yaml` |
| Grafana Dashboard | ✅ | `common/grafana-dashboard.yaml` |
| CiliumNetworkPolicy | `--network` 启用 | `common/network-policy.yaml` |
| BackupSchedule | `backup enable` 启用 | `backup-enable.yaml` |
| Restore 参考 | 按需 | `restore.yaml` |
