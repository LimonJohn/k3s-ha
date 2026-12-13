resource "libvirt_volume" "base" {
  name   = "ubuntu-26.04-base.qcow2"
  pool   = var.pool
  target = { format = { type = "qcow2" } }

  create = {
    content = {
      url = var.image_url
    }
  }
}

resource "libvirt_volume" "k3s" {
  count    = var.vm_count
  name     = "${var.vm_name_prefix}-${count.index + 1}.qcow2"
  pool     = var.pool
  capacity = var.vm_disk_gb * 1024 * 1024 * 1024
  target   = { format = { type = "qcow2" } }

  backing_store = {
    path   = libvirt_volume.base.path
    format = { type = "qcow2" }
  }
}
