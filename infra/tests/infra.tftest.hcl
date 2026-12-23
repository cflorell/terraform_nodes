# Plan-only tests for the Proxmox infrastructure root. Mock providers replace
# the live Proxmox API, so these run in CI without credentials, network access,
# or the remote state backend.

mock_provider "proxmox" {
  # Generate computed values during plan so assertions see stable values.
  override_during = plan

  mock_resource "proxmox_download_file" {
    defaults = {
      id = "local:import/test-cloud-image.qcow2"
    }
  }

  mock_resource "proxmox_virtual_environment_file" {
    defaults = {
      id = "local:snippets/cloud-init-test.yaml"
    }
  }
}

variables {
  vm_password       = "test-only"
  proxmox_password  = "test-only"
  proxmox_endpoint  = "https://proxmox.example.com:8006/"
  proxmox2_endpoint = "https://proxmox2.example.com:8006/"
  proxmox3_endpoint = "https://proxmox3.example.com:8006/"
}

run "kubernetes_vms_use_dedicated_host_and_agent" {
  command = plan

  assert {
    condition = alltrue([
      for name, vm in proxmox_virtual_environment_vm.kubernetes :
      vm.node_name == "proxmox3" &&
      vm.started &&
      vm.agent[0].enabled &&
      vm.agent[0].type == "virtio"
    ])
    error_message = "Every Kubernetes VM must run on proxmox3 with the QEMU guest agent enabled."
  }

  assert {
    condition = length(distinct([
      for vm in proxmox_virtual_environment_vm.kubernetes : vm.vm_id
    ])) == length(proxmox_virtual_environment_vm.kubernetes)
    error_message = "Kubernetes VM IDs must be unique."
  }

  assert {
    condition = alltrue([
      for name, vm in proxmox_virtual_environment_vm.kubernetes :
      vm.disk[0].size == 32 && vm.memory[0].dedicated == 4096
    ])
    error_message = "Kubernetes VMs must keep the agreed 32 GB disk / 4 GB memory shape."
  }
}

run "runner_vm_is_protected_from_self_reboot" {
  command = plan

  assert {
    condition     = proxmox_virtual_environment_vm.runner.protection
    error_message = "The runner VM must stay protected because it runs the pipeline that applies this state."
  }

  assert {
    condition     = proxmox_virtual_environment_vm.runner.reboot_after_update == false
    error_message = "The runner VM must not reboot itself as part of an in-place update."
  }

  assert {
    condition     = proxmox_virtual_environment_vm.runner.node_name == "proxmox3"
    error_message = "The runner VM belongs on proxmox3."
  }
}

run "all_guest_ids_are_unique" {
  command = plan

  assert {
    condition = length(distinct(concat(
      [
        proxmox_virtual_environment_container.authentik.vm_id,
        proxmox_virtual_environment_container.docker.vm_id,
        proxmox_virtual_environment_container.immich.vm_id,
        proxmox_virtual_environment_container.llm.vm_id,
        proxmox_virtual_environment_container.media.vm_id,
        proxmox_virtual_environment_container.media2.vm_id,
        proxmox_virtual_environment_container.podcast.vm_id,
        proxmox_virtual_environment_container.prometheus_grafana.vm_id,
        proxmox_virtual_environment_container.secrets.vm_id,
        proxmox_virtual_environment_container.torrent.vm_id,
        proxmox_virtual_environment_container.threedprint.vm_id
      ],
      [
        proxmox_virtual_environment_vm.haosova.vm_id,
        proxmox_virtual_environment_vm.runner.vm_id
      ],
      [for vm in proxmox_virtual_environment_vm.kubernetes : vm.vm_id]
    ))) == 17
    error_message = "Container and VM IDs must be unique across the whole Proxmox cluster."
  }
}

run "secrets_lxc_shape" {
  command = plan

  assert {
    condition = (
      proxmox_virtual_environment_container.secrets.node_name == "proxmox" &&
      proxmox_virtual_environment_container.secrets.cpu[0].cores == 2 &&
      proxmox_virtual_environment_container.secrets.memory[0].dedicated == 1024 &&
      proxmox_virtual_environment_container.secrets.initialization[0].hostname == "secrets"
    )
    error_message = "The secrets LXC must run on proxmox (proxmox1) with 2 CPUs, 1 GB RAM and hostname secrets."
  }
}

run "threedprint_lxc_shape" {
  command = plan

  assert {
    condition = (
      proxmox_virtual_environment_container.threedprint.node_name == "proxmox" &&
      proxmox_virtual_environment_container.threedprint.cpu[0].cores == 4 &&
      proxmox_virtual_environment_container.threedprint.memory[0].dedicated == 4096 &&
      proxmox_virtual_environment_container.threedprint.initialization[0].hostname == "3dprint" &&
      proxmox_virtual_environment_container.threedprint.features[0].nesting &&
      contains(proxmox_virtual_environment_container.threedprint.features[0].mount, "nfs")
    )
    error_message = "The 3dprint LXC must run on proxmox (proxmox1) with 4 CPUs, 4 GB RAM, Docker nesting, NFS mount support and hostname 3dprint."
  }
}

run "llm_lxc_shape" {
  command = plan

  assert {
    condition = (
      proxmox_virtual_environment_container.llm.node_name == "proxmox2" &&
      proxmox_virtual_environment_container.llm.cpu[0].cores == 4 &&
      proxmox_virtual_environment_container.llm.memory[0].dedicated == 8192 &&
      proxmox_virtual_environment_container.llm.memory[0].swap == 2048 &&
      proxmox_virtual_environment_container.llm.disk[0].size == 48 &&
      proxmox_virtual_environment_container.llm.initialization[0].hostname == "llm" &&
      proxmox_virtual_environment_container.llm.features[0].nesting
    )
    error_message = "The llm LXC must run on proxmox2 with 4 CPUs, 8 GB RAM, 2 GB swap, a 48 GB disk, Docker nesting and hostname llm."
  }
}

run "podcast_lxc_shape" {
  command = plan

  assert {
    condition = (
      proxmox_virtual_environment_container.podcast.node_name == "proxmox2" &&
      proxmox_virtual_environment_container.podcast.cpu[0].cores == 4 &&
      proxmox_virtual_environment_container.podcast.memory[0].dedicated == 8192 &&
      proxmox_virtual_environment_container.podcast.disk[0].size == 24 &&
      proxmox_virtual_environment_container.podcast.initialization[0].hostname == "podcast" &&
      proxmox_virtual_environment_container.podcast.features[0].nesting &&
      contains(proxmox_virtual_environment_container.podcast.features[0].mount, "nfs")
    )
    error_message = "The podcast LXC must run on proxmox2 with 4 CPUs, 8 GB RAM, a 24 GB disk, Docker nesting, NFS mount support and hostname podcast."
  }
}
