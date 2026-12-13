resource "libvirt_domain" "k3s" {
  count       = var.vm_count
  name        = local.nodes[count.index].name
  type        = var.domain_type
  memory      = var.vm_memory_mb
  memory_unit = "MiB"
  vcpu        = var.vm_vcpu
  autostart   = true
  running     = true

  cpu = {
    mode = "host-passthrough"
  }

  os = {
    type         = "hvm"
    type_arch    = "x86_64"
    # i440fx: вложенный KVM в WSL не поднимает virtio за q35 PCIe
    # (D3cold -> D0, устройство недоступно, root=LABEL не находится).
    type_machine = "pc"
    boot_devices = [{ dev = "hd" }]
  }

  devices = {
    disks = [
      {
        driver = { name = "qemu", type = "qcow2" }
        source = { file = { file = libvirt_volume.k3s[count.index].path } }
        target = { dev = "vda", bus = "virtio" }
      },
      {
        device = "cdrom"
        source = { file = { file = libvirt_volume.cloudinit[count.index].path } }
        target = { dev = "sda", bus = "sata" }
      },
    ]

    interfaces = [
      {
        model  = { type = "virtio" }
        source = { network = { network = libvirt_network.k3s.name } }
        mac    = { address = local.nodes[count.index].mac }
      },
    ]

    consoles = [
      {
        target = { type = "serial", port = 0 }
      },
    ]
  }
}
