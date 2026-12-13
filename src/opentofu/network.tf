resource "libvirt_network" "k3s" {
  name      = var.network_name
  autostart = true

  forward = {
    mode = "nat"
  }

  ips = [
    {
      address = var.network_gateway
      netmask = "255.255.255.0"
    }
  ]

  domain = {
    name = "do11.local"
  }

  dns = {
    enable = "yes"
  }
}
