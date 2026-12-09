# 所有虚拟机 (lb / vm-svc / k3s) 统一由一个 for_each 资源管理
# 全部从模板 full clone, VM 级参数显式声明, 不依赖模板继承
resource "proxmox_virtual_environment_vm" "nodes" {
  for_each = local.vm_nodes

  vm_id           = each.value.vmid
  name            = each.value.name
  node_name       = var.pve_node
  started         = true # apply 后立即开机
  on_boot         = true # PVE 主机重启后自启
  stop_on_destroy = true

  agent {
    enabled = true
  }

  clone {
    vm_id = each.value.template_id
    full  = true # 必须 full clone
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

  # 默认不声明磁盘 (内容与规格来自模板); 仅当 disk_size > 0 时扩容,
  # interface 必须与模板一致 (scsi0), 只增不减, 不会重建系统盘
  dynamic "disk" {
    for_each = each.value.disk_size > 0 ? [each.value.disk_size] : []
    content {
      datastore_id = "local-lvm"
      interface    = "scsi0"
      size         = disk.value
      iothread     = true
      discard      = "on"
    }
  }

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
