locals {
  nodes = [
    for i in range(var.vm_count) : {
      name = "${var.vm_name_prefix}-${i + 1}"
      ip   = cidrhost(var.network_cidr, var.first_ip_octet + i)
      mac  = var.mac_addresses[i]
    }
  ]
}

resource "libvirt_cloudinit_disk" "k3s" {
  count = var.vm_count
  name  = "${var.vm_name_prefix}-${count.index + 1}-cloudinit"

  user_data = templatefile("${path.module}/templates/user-data.yaml.tftpl", {
    hostname       = local.nodes[count.index].name
    ansible_user   = var.ansible_user
    ssh_public_key = trimspace(file(pathexpand(var.ssh_public_key_path)))
  })

  meta_data = templatefile("${path.module}/templates/meta-data.yaml.tftpl", {
    hostname = local.nodes[count.index].name
  })

  network_config = templatefile("${path.module}/templates/network-config.yaml.tftpl", {
    mac     = local.nodes[count.index].mac
    ip      = local.nodes[count.index].ip
    prefix  = 24
    gateway = var.network_gateway
  })
}

resource "libvirt_volume" "cloudinit" {
  count  = var.vm_count
  name   = "${var.vm_name_prefix}-${count.index + 1}-cloudinit.iso"
  pool   = var.pool
  # Провайдер 0.9.9 сам выставляет формат iso для cloud-init.
  target = { format = { type = "iso" } }

  create = {
    content = {
      url = libvirt_cloudinit_disk.k3s[count.index].path
    }
  }
}
