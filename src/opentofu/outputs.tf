output "inventory" {
  description = "Ansible inventory, Makefile writes it to src/ansible/inventory.yml"
  value = templatefile("${path.module}/templates/inventory.tftpl", {
    nodes                = local.nodes
    hypervisor_host      = var.hypervisor_host
    hypervisor_port      = var.hypervisor_port
    hypervisor_user      = var.hypervisor_user
    ansible_user         = var.ansible_user
    ssh_private_key_path = var.ssh_private_key_path
  })
}

output "node_ips" {
  description = "Name to address map for the k3s VMs"
  value       = { for node in local.nodes : node.name => node.ip }
}

output "ssh_check" {
  description = "Smoke test command for the first VM"
  value       = "ssh -J ${var.hypervisor_user}@${var.hypervisor_host}:${var.hypervisor_port} -i ${var.ssh_private_key_path} ${var.ansible_user}@${local.nodes[0].ip}"
}
