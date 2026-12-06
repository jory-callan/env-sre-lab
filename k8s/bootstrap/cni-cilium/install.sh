#!/bin/bash
# install.sh -- 安装 Cilium CNI (kubeProxyReplacement + Hubble)
#
# 用法:
#   bash install.sh             # 仅 CNI + KPR + Hubble(relay/metrics)
#   bash install.sh --ui        # 额外启用 Hubble UI + apply httproute-ui.yaml
#   bash install.sh --lb        # 额外启用 Cilium LB-IPAM + apply lb-ipam.yaml
#   bash install.sh --ui --lb   # 两者都装
#
# 前置条件:
#   1. k3s 已安装, /etc/rancher/k3s/config.yaml 含
#      flannel-backend: none 和 disable-kube-proxy: true
#      (由 provisioning/scripts/linux/k3s-single/install-k3s.sh 写入)
#   2. k3s servicelb 已禁用
#
# 说明:
#   - LB 层默认交给外部实现 (未来用 MetalLB), 所以默认不启用 Cilium LB-IPAM
#   - HTTPRoute 依赖 Envoy Gateway 提供的 infra-gateway/gw;
#     没有 Gateway 时只告警并跳过, 不影响 CNI 安装
set -euo pipefail

CILIUM_VERSION="1.20.4"
CHART_URL="${CHART_URL:-https://helm.cilium.io/cilium-${CILIUM_VERSION}.tgz}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CHART_FILE="${SCRIPT_DIR}/cilium-${CILIUM_VERSION}.tgz"
VALUES_FILE="${SCRIPT_DIR}/values.yaml"
LB_FILE="${SCRIPT_DIR}/lb-ipam.yaml"
HTTPROUTE_FILE="${SCRIPT_DIR}/httproute-ui.yaml"
GATEWAY_NS="${GATEWAY_NS:-infra-gateway}"
GATEWAY_NAME="${GATEWAY_NAME:-gw}"

log()  { echo ">> $*"; }
warn() { echo "[注意] $*"; }
die()  { echo "[失败] $*" >&2; exit 1; }

WITH_LB=false
WITH_UI=false
for arg in "$@"; do
    case "${arg}" in
        --lb) WITH_LB=true ;;
        --ui) WITH_UI=true ;;
        -h|--help)
            sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'
            exit 0 ;;
        *) die "未知参数: ${arg} (可用: --lb --ui --help)" ;;
    esac
done

# ---------------------------- 前置检查 --------------------------------------
kubectl get node >/dev/null 2>&1 || die "kubectl 不可用, 请先确认 kubeconfig"

# k3s 1.36 的 kube-proxy 是进程内 goroutine, 没有独立进程, 只能用 10249 端口判断
if ss -ltn 2>/dev/null | grep -q '127.0.0.1:10249'; then
    die "kube-proxy 仍在运行 (127.0.0.1:10249)。
     先在 /etc/rancher/k3s/config.yaml 加 disable-kube-proxy: true 并重启 k3s,
     否则会和 Cilium kubeProxyReplacement 同时接管 Service。"
fi

[[ -f "${VALUES_FILE}" ]] || die "缺少 ${VALUES_FILE}"

# ---------------------------- chart -----------------------------------------
if [[ ! -f "${CHART_FILE}" ]]; then
    log "本地 chart 未找到, 下载 Cilium ${CILIUM_VERSION}"
    curl -fsSL "${CHART_URL}" -o "${CHART_FILE}" --connect-timeout 30 --retry 3
fi

# ---------------------------- 安装/升级 --------------------------------------
HELM_ARGS=()
if ${WITH_LB}; then HELM_ARGS+=(--set l2announcements.enabled=true); fi
if ${WITH_UI}; then HELM_ARGS+=(--set hubble.ui.enabled=true); fi

if helm list -n kube-system 2>/dev/null | grep -q '^cilium'; then
    log "Cilium 已存在, 执行 helm upgrade (LB=${WITH_LB}, UI=${WITH_UI})"
else
    log "安装 Cilium ${CILIUM_VERSION} (LB=${WITH_LB}, UI=${WITH_UI})"
fi

helm upgrade --install cilium "${CHART_FILE}" \
    --namespace kube-system \
    -f "${VALUES_FILE}" \
    "${HELM_ARGS[@]}" \
    --wait --timeout 10m

# ---------------------------- --lb: LB-IPAM ---------------------------------
if ${WITH_LB}; then
    [[ -f "${LB_FILE}" ]] || die "缺少 ${LB_FILE}"
    log "等待 operator 创建 LB-IPAM CRD"
    for _ in $(seq 1 60); do
        kubectl get crd ciliumloadbalancerippools.cilium.io >/dev/null 2>&1 \
          && kubectl get crd ciliuml2announcementpolicies.cilium.io >/dev/null 2>&1 \
          && break
        sleep 3
    done
    kubectl wait --for condition=established --timeout=120s \
        crd/ciliumloadbalancerippools.cilium.io \
        crd/ciliuml2announcementpolicies.cilium.io

    log "应用地址池与 L2 宣告策略"
    kubectl apply -f "${LB_FILE}"
    kubectl get ciliumloadbalancerippools.cilium.io
fi

# ---------------------------- --ui: Hubble UI + HTTPRoute -------------------
if ${WITH_UI}; then
    [[ -f "${HTTPROUTE_FILE}" ]] || die "缺少 ${HTTPROUTE_FILE}"
    if kubectl get gateway "${GATEWAY_NAME}" -n "${GATEWAY_NS}" >/dev/null 2>&1; then
        log "应用 Hubble UI 的 HTTPRoute"
        kubectl apply -f "${HTTPROUTE_FILE}"
        kubectl -n kube-system get httproute hubble-ui
    else
        warn "未找到 Gateway ${GATEWAY_NS}/${GATEWAY_NAME}, 跳过 HTTPRoute。
     装好 Envoy Gateway 后执行: kubectl apply -f ${HTTPROUTE_FILE}"
    fi
fi

# ---------------------------- 验证 ------------------------------------------
kubectl -n kube-system rollout status ds/cilium --timeout=300s
kubectl -n kube-system exec ds/cilium -- cilium status --brief || true

echo
kubectl get node
if ${WITH_LB}; then
    kubectl get ciliumloadbalancerippools.cilium.io
fi
echo "[OK] Cilium 安装完成"
echo "   Hubble UI: kubectl port-forward -n kube-system svc/hubble-ui 12000:80"
