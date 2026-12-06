output "lb" {
  value = {
    vmid   = proxmox_virtual_environment_vm.lb.vm_id
    name   = proxmox_virtual_environment_vm.lb.name
    ip     = var.lb.ip
    cores  = var.lb.cores
    memory = var.lb.memory
  }
}

output "k3s_nodes" {
  value = {
    for key, node in proxmox_virtual_environment_vm.k3s : key => {
      vmid   = node.vm_id
      name   = node.name
      ip     = var.k3s_nodes[key].ip
      cores  = var.k3s_nodes[key].cores
      memory = var.k3s_nodes[key].memory
    }
  }
}
