variable "pve_endpoint" {
  description = "PVE API endpoint"
  type        = string
  default     = "https://192.168.5.2:8006/"
}

variable "pve_api_token" {
  description = "PVE API token (full string: user@realm!tokenid=secret)"
  type        = string
  sensitive   = true
}

variable "pve_node" {
  description = "PVE node name (single node)"
  type        = string
  default     = "pve"
}

variable "vm_root_password" {
  description = "root password injected via cloud-init"
  type        = string
  sensitive   = true
  default     = "root"
}

variable "gateway" {
  type    = string
  default = "192.168.5.1"
}

# LB 节点: HAProxy L4 透传 + PROXY Protocol
# 251 由 cloud-init 开机前静态配置 (SSH 入口), 252-254 由 ansible/lb 绑定
variable "lb" {
  type = object({
    ip          = string
    vmid        = number
    template_id = number
    cores       = number
    memory      = number
  })
  default = {
    ip          = "192.168.5.251"
    vmid        = 100
    template_id = 901
    cores       = 1
    memory      = 1024
  }
}

# 服务型虚拟机 vm-svc: 独立承载通用服务, 同样从 901 full clone
variable "svc" {
  type = object({
    ip          = string
    vmid        = number
    template_id = number
    cores       = number
    memory      = number
    disk_size   = number # 系统盘目标大小 GB, 需大于模板 901 的 60G
    boot_order  = number
  })
  default = {
    ip          = "192.168.5.9"
    vmid        = 150
    template_id = 901
    cores       = 2
    memory      = 4096
    disk_size   = 100
    boot_order  = 13
  }
}

# k3s 节点: 只创建 VM + 静态 IP
variable "k3s_nodes" {
  description = "k3s 节点规格表 (shared / staging / prod)"
  type = map(object({
    vmid       = number # VMID, PVE 内唯一
    ip         = string # 开机前由 cloud-init 静态注入的地址
    cores      = number # vCPU 数
    memory     = number # 内存 MB
    boot_order = number # 宿主机重启时的启动顺序, 需大于 LB 的 1
  }))
  default = {
    shared = {
      vmid       = 110
      ip         = "192.168.5.10"
      cores      = 4
      memory     = 16384
      boot_order = 10
    }
    # dev = {
    #   vmid       = 120
    #   ip         = "192.168.5.30"
    #   cores      = 2
    #   memory     = 8192
    #   boot_order = 11
    # }
    # staging = {
    #   vmid       = 130
    #   ip         = "192.168.5.30"
    #   cores      = 2
    #   memory     = 8192
    #   boot_order = 11
    # }
    prod = {
      vmid       = 140
      ip         = "192.168.5.40"
      cores      = 2
      memory     = 8192
      boot_order = 12
    }
  }
}
