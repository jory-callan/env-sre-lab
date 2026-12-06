#!/bin/bash
# uninstall.sh — 清理测试链路 A（删除命名空间即可，无 hostPath/PVC 残留）
set -euo pipefail
NS="test-vlogs-vlagent"

kubectl delete namespace "$NS" --ignore-not-found --wait=false

# VLAgent 的 k8sCollector 由 Operator 自动创建集群级 RBAC。
# 只清理 subject 命名空间为本测试环境的绑定，避免误删其他 vlagent 的 RBAC。
for crb in $(kubectl get clusterrolebinding -o jsonpath='{range .items[?(@.subjects[0].namespace=="'"$NS"'")]}{.metadata.name}{"\n"}{end}'); do
    role=$(kubectl get clusterrolebinding "$crb" -o jsonpath='{.roleRef.name}' 2>/dev/null || true)
    kubectl delete clusterrolebinding "$crb" --ignore-not-found
    [ -n "$role" ] && kubectl delete clusterrole "$role" --ignore-not-found
done

echo ">> 已提交删除命名空间 $NS（后台回收，稍后可用 kubectl get ns 确认）"
