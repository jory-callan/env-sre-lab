output "lb" {
  value = {
    vmid   = proxmox_virtual_environment_vm.nodes["lb"].vm_id
    name   = proxmox_virtual_environment_vm.nodes["lb"].name
    ip     = var.lb.ip
    cores  = var.lb.cores
    memory = var.lb.memory
  }
}

output "svc" {
  value = {
    vmid      = proxmox_virtual_environment_vm.nodes["svc"].vm_id
    name      = proxmox_virtual_environment_vm.nodes["svc"].name
    ip        = var.svc.ip
    cores     = var.svc.cores
    memory    = var.svc.memory
    disk_size = var.svc.disk_size
  }
}

output "k3s_nodes" {
  value = {
    for key, node in var.k3s_nodes : key => {
      vmid   = proxmox_virtual_environment_vm.nodes["vm-${key}"].vm_id
      name   = proxmox_virtual_environment_vm.nodes["vm-${key}"].name
      ip     = node.ip
      cores  = node.cores
      memory = node.memory
    }
  }
}
