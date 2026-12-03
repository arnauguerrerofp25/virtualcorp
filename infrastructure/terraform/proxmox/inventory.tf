# Inventari Ansible dels serveis gestionats per Terraform (activitat 5).
# Les MAC i les adreces s'obtenen dels recursos: no s'editen a mà.
locals {
  # Servei -> recurs, xarxa de VirtualCorp i grup Ansible que el selecciona
  services = {
    dhcp01 = {
      resource = proxmox_virtual_environment_container.dhcp01
      network  = "privada"
      group    = "kea_dhcp"
    }
    dns01 = {
      resource = proxmox_virtual_environment_container.dns01
      network  = "privada"
      group    = "bind_dns"
    }
  }

  service_cidrs = {
    for name, s in local.services :
    name => s.resource.initialization[0].ip_config[0].ipv4[0].address
  }

  # vcorp_ipv4_cidr i ansible_host només si l'adreça és estàtica a Terraform
  service_hosts = {
    for name, s in local.services : name => {
      for key, value in {
        hostname          = s.resource.initialization[0].hostname
        vcorp_vm_id       = tostring(s.resource.vm_id)
        vcorp_mac_address = lower(s.resource.network_interface[0].mac_address)
        vcorp_network     = s.network
        vcorp_ipv4_cidr   = local.service_cidrs[name] == "dhcp" ? null : local.service_cidrs[name]
        ansible_host      = local.service_cidrs[name] == "dhcp" ? null : split("/", local.service_cidrs[name])[0]
      } : key => value if value != null
    }
  }

  ansible_inventory = {
    all = {
      children = {
        proxmox_lxc = {
          children = merge(
            { terraform_services = { hosts = local.service_hosts } },
            {
              for group in distinct([for s in values(local.services) : s.group]) : group => {
                hosts = { for name, s in local.services : name => {} if s.group == group }
              }
            }
          )
        }
      }
    }
  }
}

resource "local_file" "ansible_inventory" {
  filename        = "${path.module}/../../../automation/ansible/inventories/proxmox_lxc.yml"
  content         = "# Generat per Terraform (infrastructure/terraform/proxmox). No l'editeu a mà.\n${yamlencode(local.ansible_inventory)}"
  file_permission = "0644"
}
