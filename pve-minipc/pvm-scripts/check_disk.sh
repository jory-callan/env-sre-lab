echo "===== Proxmox 存储层视图 ====="
pvesm status | grep -E "Name|local-lvm"

echo ""
echo "===== 卷组 (VG) 物理空间 ====="
vgs

echo ""
echo "===== thin pool 实际占用（关键！）====="
lvs -a pve/data -o name,size,data_percent,metadata_percent

echo ""
echo "===== 各虚拟盘标称 vs 实际 ====="
lvs -a -o name,size,data_percent,pool_lv | grep -E "vm--disk-|base-|snap"

echo ""
echo "===== 宿主文件系统（仅参考，不含 thin 真实占用）====="
df -h | grep -E "pve|mapper"