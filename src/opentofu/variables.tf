variable "libvirt_uri" {
  description = "Libvirt connection URI on the hypervisor"
  type        = string
  default     = "qemu:///system"
}

variable "pool" {
  description = "Libvirt storage pool for disks and cloud-init ISOs"
  type        = string
  default     = "default"
}

variable "network_name" {
  description = "Libvirt NAT network name"
  type        = string
  default     = "do11"
}

variable "network_cidr" {
  description = "Cluster network CIDR"
  type        = string
  default     = "192.168.123.0/24"
}

variable "network_gateway" {
  description = "Gateway inside the libvirt NAT network"
  type        = string
  default     = "192.168.123.1"
}

variable "vm_count" {
  description = "Number of k3s VMs"
  type        = number
  default     = 3
}

variable "vm_name_prefix" {
  description = "VM hostname prefix"
  type        = string
  default     = "k3s"
}

variable "domain_type" {
  description = "Libvirt domain type: kvm when nested virtualization is available, qemu otherwise"
  type        = string
  default     = "kvm"
}

variable "vm_vcpu" {
  description = "vCPU per VM"
  type        = number
  default     = 2
}

variable "vm_memory_mb" {
  description = "Memory per VM in MiB"
  type        = number
  default     = 3072
}

variable "vm_disk_gb" {
  description = "Disk size per VM in GiB"
  type        = number
  default     = 20
}

variable "first_ip_octet" {
  description = "Last octet of the first VM address"
  type        = number
  default     = 11
}

variable "mac_addresses" {
  description = "Deterministic MAC addresses, one per VM"
  type        = list(string)
  default = [
    "52:54:00:11:22:31",
    "52:54:00:11:22:32",
    "52:54:00:11:22:33",
  ]
}

variable "image_url" {
  description = "Ubuntu 26.04 cloud image"
  type        = string
  default     = "https://cloud-images.ubuntu.com/releases/26.04/release/ubuntu-26.04-server-cloudimg-amd64.img"
}

variable "image_sha256" {
  description = "Expected cloud image checksum, documented and checked by scripts/fetch-image.sh"
  type        = string
  default     = "5645d0318ad21f643ebb1ac4567514620e9893380b07b0201fda163baa5b7eb5"
}

variable "ansible_user" {
  description = "User created by cloud-init on every VM"
  type        = string
  default     = "ansible"
}

variable "ssh_public_key_path" {
  description = "Public key installed into the ansible user"
  type        = string
  default     = "~/DO11/keys/do11.pub"
}

variable "hypervisor_host" {
  description = "Address Ansible uses to reach the hypervisor from Debian"
  type        = string
  default     = "127.0.0.1"
}

variable "hypervisor_port" {
  description = "SSH port of the hypervisor"
  type        = number
  default     = 2223
}

variable "hypervisor_user" {
  description = "SSH user on the hypervisor"
  type        = string
  default     = "nekou"
}

variable "ssh_private_key_path" {
  description = "Private key used by Ansible on Debian"
  type        = string
  default     = "~/.ssh/do11/do11"
}
