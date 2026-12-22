terraform {
  required_providers {
    libvirt = {
      source  = "dmacvicar/libvirt"
      version = "~> 0.9.9"
    }
  }
}

provider "libvirt" {
  uri = "qemu:///system"
}

locals {
  gateway = "10.17.3.1"

  nodes = {
    server = { ip = "10.17.3.11", memory = 3072 }
    agent1 = { ip = "10.17.3.12", memory = 2048 }
    agent2 = { ip = "10.17.3.13", memory = 2048 }
  }

  ssh_key = trimspace(file(pathexpand("~/.ssh/id_ed25519.pub")))
}

resource "libvirt_network" "k3s" {
  name      = "k3s"
  autostart = true
  forward   = { mode = "nat" }
  ips       = [{ address = local.gateway, netmask = "255.255.255.0" }]
}

resource "libvirt_volume" "base" {
  name   = "noble-base.qcow2"
  pool   = "homelab"
  target = { format = { type = "qcow2" } }
  create = {
    content = {
      url = "https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64.img"
    }
  }
}

resource "libvirt_volume" "disk" {
  for_each = local.nodes

  name     = "k3s-${each.key}.qcow2"
  pool     = "homelab"
  capacity = 10737418240 # 10 ГиБ
  target   = { format = { type = "qcow2" } }
  backing_store = {
    path   = libvirt_volume.base.path
    format = { type = "qcow2" }
  }
}

resource "libvirt_cloudinit_disk" "init" {
  for_each = local.nodes

  name = "k3s-${each.key}-init"

  user_data = <<-EOF
    #cloud-config
    users:
      - name: kotik
        sudo: ALL=(ALL) NOPASSWD:ALL
        shell: /bin/bash
        ssh_authorized_keys:
          - ${local.ssh_key}
  EOF

  meta_data = <<-EOF
    instance-id: k3s-${each.key}
    local-hostname: k3s-${each.key}
  EOF

  network_config = <<-EOF
    version: 2
    ethernets:
      primary:
        match:
          name: "en*"
        dhcp4: false
        addresses: [${each.value.ip}/24]
        routes:
          - to: default
            via: ${local.gateway}
        nameservers:
          addresses: [${local.gateway}]
  EOF
}

resource "libvirt_volume" "init" {
  for_each = local.nodes

  name = "k3s-${each.key}-init.iso"
  pool = "homelab"
  create = {
    content = { url = libvirt_cloudinit_disk.init[each.key].path }
  }
}

resource "libvirt_domain" "node" {
  for_each = local.nodes

  name        = "k3s-${each.key}"
  type        = "kvm"
  vcpu        = 2
  memory      = each.value.memory
  memory_unit = "MiB"
  running     = true

  os       = { type = "hvm", type_arch = "x86_64", type_machine = "q35" }
  cpu      = { mode = "host-passthrough" }
  features = { acpi = true }

  devices = {
    disks = [
      {
        source = { volume = { pool = "homelab", volume = libvirt_volume.disk[each.key].name } }
        target = { dev = "vda", bus = "virtio" }
        driver = { type = "qcow2" }
      },
      {
        device = "cdrom"
        source = { volume = { pool = "homelab", volume = libvirt_volume.init[each.key].name } }
        target = { dev = "sda", bus = "sata" }
      }
    ]

    interfaces = [
      {
        model  = { type = "virtio" }
        source = { network = { network = libvirt_network.k3s.name } }
      }
    ]

    serials  = [{ target = { port = 0 } }]
    consoles = [{ target = { type = "serial", port = 0 } }]
  }
}

output "nodes" {
  value = { for name, node in local.nodes : name => node.ip }
}