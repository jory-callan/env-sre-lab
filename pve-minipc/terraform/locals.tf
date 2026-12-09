# 节点规格归一: 把 lb / svc / k3s_nodes 三个变量合成同一张表
# key 即资源实例名 (nodes["lb"] / nodes["vm-shared"] ...); 新增节点只改这里
locals {
  vm_nodes = merge(
    {
      lb = {
        name        = "lb"
        vmid        = var.lb.vmid
        template_id = var.lb.template_id
        ip          = var.lb.ip
        cores       = var.lb.cores
        memory      = var.lb.memory
        disk_size   = 0 # 0 = 不改磁盘, 完全沿用模板
        boot_order  = 1 # order 越小越先启动
      }
      svc = {
        name        = "vm-svc"
        vmid        = var.svc.vmid
        template_id = var.svc.template_id
        ip          = var.svc.ip
        cores       = var.svc.cores
        memory      = var.svc.memory
        disk_size   = var.svc.disk_size
        boot_order  = var.svc.boot_order
      }
    },
    {
      for k, n in var.k3s_nodes : "vm-${k}" => {
        name        = "vm-${k}"
        vmid        = n.vmid
        template_id = var.lb.template_id
        ip          = n.ip
        cores       = n.cores
        memory      = n.memory
        disk_size   = 0
        boot_order  = n.boot_order
      }
    }
  )
}
