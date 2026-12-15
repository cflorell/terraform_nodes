resource "proxmox_virtual_environment_container" "secrets" {
  description           = "Vaultwarden secrets host managed by Terraform\n"
  environment_variables = {}
  node_name             = "proxmox"
  protection            = false
  start_on_boot         = true
  started               = true
  tags                  = []
  template              = false
  unprivileged          = false
  vm_id                 = 110

  console {
    enabled   = true
    tty_count = 2
    type      = "tty"
  }

  cpu {
    architecture = "amd64"
    cores        = 2
    limit        = 0
  }

  disk {
    acl           = false
    datastore_id  = "local-lvm"
    mount_options = []
    quota         = false
    replicate     = false
    size          = 16
  }

  # nesting is what lets Docker run inside the container; no NFS mount is
  # needed since the vault data lives on the container's local disk.
  features {
    fuse    = true
    keyctl  = false
    mknod   = false
    mount   = []
    nesting = true
  }

  initialization {
    hostname = "secrets"

    ip_config {
      ipv4 {
        address = "dhcp"
        gateway = ""
      }

      ipv6 {
        address = "auto"
        gateway = ""
      }
    }

    # Created by Terraform, so the root credentials Ansible connects with are
    # set here rather than imported from a pre-existing container.
    user_account {
      keys     = var.vm_ssh_public_keys
      password = var.vm_password
    }
  }

  memory {
    dedicated = 1024
    swap      = 512
  }

  network_interface {
    bridge       = "vmbr0"
    enabled      = true
    firewall     = false
    host_managed = false
    mac_address  = "BC:24:11:5E:C7:01"
    mtu          = 0
    name         = "eth0"
    rate_limit   = 0
    vlan_id      = 0
  }

  operating_system {
    template_file_id = var.lxc_template_file_id
    type             = "debian"
  }

  lifecycle {
    # The provider does not round-trip these imported/default fields cleanly.
    ignore_changes = [
      environment_variables,
      operating_system[0].template_file_id,
      timeout_clone,
      timeout_create,
      timeout_delete,
      timeout_start,
      timeout_update,
      initialization[0].user_account,
      vm_id,
    ]

    prevent_destroy = true
  }
}
