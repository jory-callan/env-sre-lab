#!/bin/bash
# install.sh — Valkey 实例管理脚本
# Usage:
#   bash install.sh install [--network|-n]   部署集群及基础运行特性，-n 追加网络策略
#   bash install.sh backup enable             启用备份调度
#   bash install.sh backup disable            停用备份调度
#   bash install.sh backup status             查看备份状态
#   bash install.sh restore [<backup-name>]   从备份恢复为新集群
#   bash install.sh uninstall                 卸载 Cluster CR 及生产资产（保留 PVC/数据）
#   bash install.sh purge                     完全清理（删除 namespace 及所有资源）
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ===== 配置区 =====
NAME="valkey"
NAMESPACE="valkey"
CLUSTER_DEF="valkey"
TOPOLOGY="replication-8"
SERVICE_VERSION="8.1.8"
CR_FILE="$SCRIPT_DIR/cluster.yaml"
SECRET_FILE="$SCRIPT_DIR/secret-account.yaml"

# 基础运行特性（install 默认部署）
PDB_FILE="$SCRIPT_DIR/../common/pdb.yaml"
POD_SCRAPE_FILE="$SCRIPT_DIR/../common/vmpodscrape.yaml"
ALERT_FILE="$SCRIPT_DIR/../common/vmrule-alerts.yaml"
GRAFANA_FILE="$SCRIPT_DIR/../common/grafana-dashboard.yaml"

# 网络策略（需用 --network / -n 单独控制）
NETPOL_FILE="$SCRIPT_DIR/../common/network-policy.yaml"

# 备份调度（subcommand: backup enable/disable/status）
BACKUP_SCHEDULE_FILE="$SCRIPT_DIR/backup-enable.yaml"
# ===================

# ─────────────────────────────────────
# install — 基础部署
# ─────────────────────────────────────
install() {
  local WITH_NETWORK=false
  if [[ "${2:-}" == "--network" || "${2:-}" == "-n" ]]; then
    WITH_NETWORK=true
  fi

  echo "=== 部署 Valkey 实例 ==="
  kubectl create namespace "$NAMESPACE" --dry-run=client -o yaml | kubectl apply -f -
  kubectl apply -f "$SECRET_FILE" --namespace "$NAMESPACE" 2>/dev/null || true
  kubectl apply -f "$CR_FILE" --namespace "$NAMESPACE"
  echo "  ✅ Cluster"

  apply_if_exists "$PDB_FILE" "PodDisruptionBudget"
  apply_if_exists "$POD_SCRAPE_FILE" "VMPodScrape（监控采集）"
  apply_if_exists "$ALERT_FILE" "VMRule（告警规则）"
  apply_if_exists "$GRAFANA_FILE" "Grafana Dashboard"

  if $WITH_NETWORK; then
    apply_if_exists "$NETPOL_FILE" "CiliumNetworkPolicy（网络策略）"
  fi

  echo "✅ Valkey 部署完成"
  echo ""
  echo "提示：如需启用备份调度，执行：bash install.sh backup enable"
}

# ─────────────────────────────────────
# backup — 备份调度管理
# ─────────────────────────────────────
backup() {
  local ACTION="${2:-help}"

  case "$ACTION" in
    enable)
      if [ ! -f "$BACKUP_SCHEDULE_FILE" ]; then
        echo "❌ 未找到备份调度配置: $BACKUP_SCHEDULE_FILE"
        exit 1
      fi
      echo "=== 启用备份调度 ==="
      if kubectl get backuprepo --no-headers 2>/dev/null | grep -q Ready; then
        kubectl apply -f "$BACKUP_SCHEDULE_FILE"
        echo "✅ 备份调度已启用"
        echo "   查看: kubectl get backupschedule -n $NAMESPACE"
      else
        echo "❌ BackupRepo 未就绪。请先创建："
        echo "   kubectl apply -f ../../common/backuprepo/credential-secret.yaml"
        echo "   kubectl apply -f ../../common/backuprepo/backuprepo.yaml"
        exit 1
      fi
      ;;
    disable)
      echo "=== 停用备份调度 ==="
      if [ -f "$BACKUP_SCHEDULE_FILE" ]; then
        kubectl delete -f "$BACKUP_SCHEDULE_FILE" --ignore-not-found 2>/dev/null || true
      fi
      echo "✅ 备份调度已停用"
      ;;
    status)
      echo "=== 备份状态 ==="
      echo ""
      echo "── 备份仓库 ──"
      kubectl get backuprepo -o wide 2>/dev/null || echo "（无）"
      echo ""
      echo "── 备份调度 ──"
      kubectl get backupschedule -n "$NAMESPACE" 2>/dev/null || echo "（未配置）"
      echo ""
      echo "── 备份记录 ──"
      kubectl get backup -n "$NAMESPACE" --sort-by=.metadata.creationTimestamp 2>/dev/null || echo "（尚无备份记录）"
      echo ""
      echo "── MinIO 存储 ──"
      local MINIO_POD
      MINIO_POD=$(kubectl get pod -n minio -l app=minio -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)
      if [ -n "$MINIO_POD" ]; then
        kubectl exec -n minio "$MINIO_POD" -c minio -- sh -c " \
          mc alias set myminio http://localhost:9000 svc-poweruser ZYz04aZn0xQpzn8l 2>/dev/null; \
          mc du myminio/kubeblocks-backup --recursive 2>/dev/null || echo '（桶为空或无访问权限）'" 2>/dev/null || echo "（无法连接 MinIO）"
      else
        echo "（MinIO 未就绪）"
      fi
      ;;
    *)
      echo "用法: bash install.sh backup [enable|disable|status]"
      exit 1
      ;;
  esac
}

# ─────────────────────────────────────
# restore — 从备份恢复
# ─────────────────────────────────────
restore() {
  local BACKUP_NAME="${2:-}"

  if [ -z "$BACKUP_NAME" ]; then
    echo "=== 最近备份记录 ==="
    kubectl get backup -n "$NAMESPACE" --sort-by=.metadata.creationTimestamp 2>/dev/null || echo "（尚无备份记录）"
    echo ""
    echo "用法: bash install.sh restore <backup-name>"
    echo "  从指定备份恢复为新集群。"
    echo ""
    echo "示例:"
    echo "  bash install.sh restore valkey-valkey-backup-datafile-202607210310"
    exit 0
  fi

  if ! kubectl get backup "$BACKUP_NAME" -n "$NAMESPACE" &>/dev/null; then
    echo "❌ 备份 $BACKUP_NAME 不存在（命名空间: ${NAMESPACE}）"
    echo "   查看可用备份：kubectl get backup -n $NAMESPACE"
    exit 1
  fi

  local RESTORE_CLUSTER_NAME="valkey-restore-${BACKUP_NAME//_/-}"
  if [ ${#RESTORE_CLUSTER_NAME} -gt 63 ]; then
    RESTORE_CLUSTER_NAME="valkey-restore-${BACKUP_NAME: -30}"
    RESTORE_CLUSTER_NAME="${RESTORE_CLUSTER_NAME//_/-}"
  fi

  echo "=== 从备份恢复 ==="
  echo "  备份: $BACKUP_NAME"
  echo "  新集群: $RESTORE_CLUSTER_NAME"

  kubectl apply -n "$NAMESPACE" -f - <<EOF
apiVersion: apps.kubeblocks.io/v1
kind: Cluster
metadata:
  name: $RESTORE_CLUSTER_NAME
  namespace: $NAMESPACE
spec:
  restore:
    source:
      apiGroup: dataprotection.kubeblocks.io
      kind: Backup
      name: $BACKUP_NAME
      namespace: $NAMESPACE
    parameters:
      dataprotection.kubeblocks.io/source-target-name: $NAME
      dataprotection.kubeblocks.io/volume-restore-policy: Parallel
      dataprotection.kubeblocks.io/restore-env: '[{"name":"DATA_REPLICA_COUNT","value":"2"},{"name":"POST_RESTORE_SENTINEL_EXPECTED_COUNT","value":"3"}]'
  terminationPolicy: Delete
  clusterDef: $CLUSTER_DEF
  topology: $TOPOLOGY
  componentSpecs:
    - name: $NAME
      serviceVersion: "$SERVICE_VERSION"
      disableExporter: false
      replicas: 2
      systemAccounts:
        - name: default
          secretRef:
            name: valkey-account
            namespace: valkey
      resources:
        limits:
          memory: 512Mi
      volumeClaimTemplates:
        - name: data
          spec:
            storageClassName: "nfs-client"
            accessModes:
              - ReadWriteOnce
            resources:
              requests:
                storage: 5Gi
    - name: valkey-sentinel
      serviceVersion: "$SERVICE_VERSION"
      replicas: 3
      systemAccounts:
        - name: default
          secretRef:
            name: valkey-account
            namespace: valkey
      resources:
        limits:
          memory: 256Mi
      volumeClaimTemplates:
        - name: data
          spec:
            storageClassName: "nfs-client"
            accessModes:
              - ReadWriteOnce
            resources:
              requests:
                storage: 1Gi
EOF

  echo "✅ 恢复集群 $RESTORE_CLUSTER_NAME 已提交"
  echo "   查看状态: kubectl get cluster -n $NAMESPACE -w"
  echo ""
  echo "恢复完成后，如需清理临时集群："
  echo "  kubectl delete cluster -n $NAMESPACE $RESTORE_CLUSTER_NAME"
}

# ─────────────────────────────────────
# uninstall — 卸载集群
# ─────────────────────────────────────
uninstall() {
  echo "=== 卸载 Valkey 实例 ==="
  kubectl delete -f "$CR_FILE" --namespace "$NAMESPACE" 2>/dev/null || true
  echo "  ✅ Cluster CR"

  kubectl delete -f "$POD_SCRAPE_FILE" --namespace "$NAMESPACE" --ignore-not-found 2>/dev/null || true
  kubectl delete -f "$ALERT_FILE" --namespace "$NAMESPACE" --ignore-not-found 2>/dev/null || true
  kubectl delete -f "$NETPOL_FILE" --namespace "$NAMESPACE" --ignore-not-found 2>/dev/null || true
  kubectl delete -f "$PDB_FILE" --namespace "$NAMESPACE" --ignore-not-found 2>/dev/null || true
  [ -f "$GRAFANA_FILE" ] && kubectl delete -f "$GRAFANA_FILE" --ignore-not-found 2>/dev/null || true

  echo "✅ 卸载完成（PVC 及数据已保留）"
  echo "提示：如需完全清理，执行：bash install.sh purge"
}

# ─────────────────────────────────────
# purge — 完全清理
# ─────────────────────────────────────
purge() {
  echo "=== 完全清理 Valkey 实例 ==="
  kubectl delete -f "$CR_FILE" --namespace "$NAMESPACE" 2>/dev/null || true
  kubectl delete pvc --namespace "$NAMESPACE" --all --ignore-not-found 2>/dev/null || true
  kubectl delete namespace "$NAMESPACE" --ignore-not-found
  [ -f "$GRAFANA_FILE" ] && kubectl delete -f "$GRAFANA_FILE" --ignore-not-found 2>/dev/null || true
  echo "✅ Valkey 实例已完全清理"
}

# ─────────────────────────────────────
# 工具函数
# ─────────────────────────────────────
apply_if_exists() {
  local file="$1"
  local label="$2"
  if [ -f "$file" ]; then
    kubectl apply -f "$file" &>/dev/null && echo "  ✅ $label"
  fi
}

# ─────────────────────────────────────
# 帮助信息
# ─────────────────────────────────────
usage() {
  echo "用法: bash install.sh <command> [options]"
  echo ""
  echo "命令:"
  echo "  install [--network|-n]   部署集群及基础运行特性"
  echo "                           --network 追加部署 CiliumNetworkPolicy"
  echo "  backup enable            启用备份调度"
  echo "  backup disable           停用备份调度"
  echo "  backup status            查看备份状态"
  echo "  restore [<backup-name>]  从备份恢复为新集群"
  echo "  uninstall                卸载集群（保留 PVC/数据）"
  echo "  purge                    完全清理（删除 namespace 及所有资源）"
}

# ─────────────────────────────────────
# 入口
# ─────────────────────────────────────
case "${1:-help}" in
  install)  install "$@" ;;
  backup)   backup "$@" ;;
  restore)  restore "$@" ;;
  uninstall) uninstall ;;
  purge)    purge ;;
  help|--help|-h) usage ;;
  *) echo "未知命令: $1"; usage; exit 1 ;;
esac
