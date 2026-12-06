# LB 节点: 从 901 模板 full clone, 所有 VM 级参数显式声明, 不依赖模板继承
# 不声明 disk 块: 磁盘内容来自模板, 避免 provider 默认 size=8 重建系统盘
resource "proxmox_virtual_environment_vm" "lb" {
  vm_id           = var.lb.vmid
  name            = "lb"
  node_name       = var.pve_node
  started         = true # apply 后立即开机
  on_boot         = true # PVE 主机重启后自启
  stop_on_destroy = true

  agent {
    enabled = true
  }

  clone {
    vm_id = var.lb.template_id
    full  = true
  }

  # VM 级参数全部显式声明, 不依赖模板继承值
  # provider 默认: cpu.type=qemu64 / machine=pc / bios=seabios, 必须覆盖
  cpu {
    type    = "host"
    cores   = var.lb.cores
    sockets = 1
  }
  memory {
    dedicated = var.lb.memory
  }
  machine       = "q35"
  bios          = "ovmf"
  scsi_hardware = "virtio-scsi-single"

  efi_disk {
    datastore_id      = "local-lvm"
    type              = "4m"
    pre_enrolled_keys = false
  }

  # 开机自启 + 启停顺序: order 越小越先启动
  startup {
    order      = 1
    up_delay   = 60
    down_delay = 30
  }

  initialization {
    ip_config {
      ipv4 {
        address = "${var.lb.ip}/24"
        gateway = var.gateway
      }
    }
    user_account {
      username = "root"
      password = var.vm_root_password
    }
  }

  network_device {
    bridge = "vmbr0"
  }
}

# k3s 节点 (vm-shared / vm-staging / vm-prod)
# 与 LB 同样从 901 full clone; VM 级参数全部显式声明, 不依赖模板继承
# 只创建 VM + 静态 IP + QGA, 不装 k3s (后续任务处理)
resource "proxmox_virtual_environment_vm" "k3s" {
  for_each = var.k3s_nodes

  vm_id           = each.value.vmid
  name            = "vm-${each.key}"
  node_name       = var.pve_node
  started         = true # apply 后立即开机
  on_boot         = true # PVE 宿主机重启后自启
  stop_on_destroy = true

  agent {
    enabled = true
  }

  clone {
    vm_id = var.lb.template_id # 901
    full  = true               # 必须 full clone
  }

  # 显式声明, 避免 provider 默认值 (qemu64/pc/seabios) 覆盖模板的 host/q35/ovmf
  cpu {
    type    = "host"
    cores   = each.value.cores
    sockets = 1
  }
  memory {
    dedicated = each.value.memory
  }
  machine       = "q35"
  bios          = "ovmf"
  scsi_hardware = "virtio-scsi-single"

  efi_disk {
    datastore_id      = "local-lvm"
    type              = "4m"
    pre_enrolled_keys = false
  }

  # 启动顺序排在 LB (order=1) 之后; 延迟沿用 300s 默认
  startup {
    order      = each.value.boot_order
    up_delay   = 60
    down_delay = 30
  }

  initialization {
    ip_config {
      ipv4 {
        address = "${each.value.ip}/24"
        gateway = var.gateway
      }
    }
    user_account {
      username = "root"
      password = var.vm_root_password
    }
  }

  network_device {
    bridge = "vmbr0"
  }
}
