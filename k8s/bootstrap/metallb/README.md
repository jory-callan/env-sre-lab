# MetalLB

裸机环境的 LoadBalancer 实现，L2 模式（无需 BGP）。

## 部署

```bash
bash install.sh
```

脚本会：安装 chart 到官方命名空间 `metallb-system` → 创建 `IPAddressPool/shared` 与 `L2Advertisement/shared`。

## VIP

地址池 IP 直接维护在 `pool.yaml`（当前 `192.168.5.250/32`），无需环境变量。

## 验证

```bash
kubectl -n metallb-system get pods
kubectl get svc -A | grep LoadBalancer   # EXTERNAL-IP 应显示池中地址
```

## 卸载

```bash
helm uninstall metallb -n metallb-system
kubectl delete ns metallb-system
```

CRD 会保留，如需彻底清除：`kubectl get crd | grep metallb.io | awk '{print $1}' | xargs kubectl delete crd`。
