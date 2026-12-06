# Velero — 集群资源备份

Velero 是一款 Kubernetes 集群资源备份与恢复工具，支持将 K8s API 资源（Deployment、ConfigMap、Secret、PVC 等）备份到对象存储。

## 与 etcd 备份的关系

| 维度 | etcd 快照（K3s 原生） | Velero |
|------|----------------------|--------|
| 备份粒度 | 整个集群状态 | 按 namespace / 资源类型选择 |
| 适用场景 | 集群灾难恢复 | 应用误删、迁移、回滚 |
| 恢复范围 | 整个集群 | 可选 namespace 或应用 |
| PV 数据 | 不备份 | 支持（通过 CSI 插件，当前环境 NFS 不支持快照，已关闭） |
| 恢复速度 | 快（直接还原 etcd DB） | 需要重建资源 |

两者互补，不替代。

## 当前状态

- **未部署**，配置文件已就绪
- MinIO `velero` bucket 已创建
- 凭证已配置为 `svc-poweruser`

## 部署

```bash
bash k8s/middleware/velero/install.sh
```

## 配置

| 参数 | 值 | 说明 |
|------|------|------|
| 存储后端 | MinIO (`velero` bucket) | S3 兼容 |
| MinIO 地址 | `http://minio.minio.svc.cluster.local:80` | 集群内 DNS |
| 定时备份 | 每天 02:00 | 保留 7 天 |
| 排除命名空间 | `kube-system`, `kube-public`, `kube-node-lease` | 系统组件不备份 |
| PV 快照 | 关闭 | NFS 不支持 CSI 快照 |

## 使用

```bash
# 手动备份
velero backup create manual-$(date +%Y%m%d)

# 查看备份列表
velero backup get

# 恢复备份
velero restore create --from-backup <backup-name>

# 查看定时备份
velero schedule get
```

## 文件

| 文件 | 说明 |
|------|------|
| `install.sh` | 安装脚本 |
| `values.yaml` | Helm values |
| `secret.yaml` | MinIO 访问凭证 |

## 下一步

- 部署后执行一次手动备份验证
- 测试恢复流程
