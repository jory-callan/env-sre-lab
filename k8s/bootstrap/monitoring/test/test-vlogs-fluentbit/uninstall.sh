#!/bin/bash
# uninstall.sh — 清理测试链路 B（命名空间 + 集群级 RBAC）
set -euo pipefail
NS="test-vlogs-fluentbit"

kubectl delete namespace "$NS" --ignore-not-found --wait=false
kubectl delete clusterrolebinding test-fluent-bit --ignore-not-found
kubectl delete clusterrole test-fluent-bit --ignore-not-found

echo ">> 已提交删除命名空间 $NS 及 ClusterRole/ClusterRoleBinding"
