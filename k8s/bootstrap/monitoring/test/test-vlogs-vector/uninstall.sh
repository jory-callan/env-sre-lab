#!/bin/bash
# uninstall.sh — 清理测试链路 E（命名空间 + 集群级 RBAC）
set -euo pipefail
NS="test-vlogs-vector"

kubectl delete namespace "$NS" --ignore-not-found --wait=false
kubectl delete clusterrolebinding test-vector --ignore-not-found
kubectl delete clusterrole test-vector --ignore-not-found

echo ">> 已提交删除命名空间 $NS 及 ClusterRole/ClusterRoleBinding"
